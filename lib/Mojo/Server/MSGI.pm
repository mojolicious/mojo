package Mojo::Server::MSGI;
use Mojo::Base 'Mojo::Server';

use Carp                qw(croak);
use Compress::Raw::Zlib ();
use Mojo::Promise;
use Mojo::Transaction::WebSocket;
use Mojo::WebSocket qw(WS_BINARY WS_CLOSE WS_TEXT build_frame parse_frame);

sub run {
  my ($self, $scope, $receive, $send) = @_;

  my $type = $scope->{type};
  croak qq{Unsupported scope type "$type"} unless $type eq 'http' || $type eq 'websocket';

  my $tx = $self->build_tx;
  my $c  = {promise => Mojo::Promise->new, receive => $receive, send => $send, tx => $tx};
  if (my $server = $scope->{server}) { $tx->local_address($server->[0])->local_port($server->[1]) }
  if (my $client = $scope->{client}) { $self->_remote_address($tx, $client->[0])->remote_port($client->[1]) }

  my $req = $tx->req->parse($scope);
  $c->{ws} = Mojo::Transaction::WebSocket->new(handshake => $tx) if $type eq 'websocket';

  # The connection cannot be closed before the server is back in control, so there are no rejected promises to handle
  $c->{open} = 1;
  $req->is_finished ? $self->_request($c) : $self->_read($c);
  $c->{open} = 0;

  return $c->{promise};
}

sub to_msgi_app {
  my $self = shift;

  # Preload application and wrap it
  $self->app->server($self);
  return sub { $self->run(@_) }
}

sub _accept {
  my ($self, $c) = @_;

  my ($tx, $ws) = (delete $c->{tx}, $c->{ws});
  my $accept = {type => 'websocket.accept', headers => _headers($ws->res->headers)};
  $accept->{compression} = $ws->compressed ? 1 : 0;
  $c->{send}->($accept)->catch(sub { $self->_finish($c) });

  # The server takes care of compression
  $ws->compressed(0)->established(1);
  $tx->closed;
  $ws->on(resume => sub { $self->_frames($c) });
  $self->_frames($c);
}

sub _chunk {
  my ($c, $event) = @_;

  # Mojo::Content expects chunked transfer encoding
  my ($body, $chunk) = ($event->{body} // '', '');
  $chunk .= ($c->{chunks}++ ? "\x0d\x0a" : '') . sprintf('%x', length $body) . "\x0d\x0a$body" if length $body;
  $chunk .= ($c->{chunks}++ ? "\x0d\x0a" : '') . "0\x0d\x0a\x0d\x0a" unless $event->{more_body};

  return $chunk;
}

sub _dechunk {
  my $chunk = shift;
  my $body  = '';
  $body .= substr $chunk, 0, hex $1, '' while $chunk =~ s/^(?:\x0d\x0a)?([0-9a-f]+)\x0d\x0a//;
  return $body;
}

sub _disconnect {
  my ($self, $c) = @_;
  $c->{receive}->()->then(sub {
    return unless $c->{tx};
    shift->{type} eq 'http.disconnect' ? $self->_finish($c) : $self->_disconnect($c);
  });

  # Returning the promise would chain it to the previous one
  return undef;
}

sub _finish {
  my ($self, $c) = @_;
  $_->closed for grep {defined} delete @$c{qw(tx ws)};
  $c->{promise}->resolve;
}

sub _frames {
  my ($self, $c) = @_;

  # Protect from resume event recursion, and wait for the server to catch up
  return if $c->{writing} || !(my $ws = $c->{ws});
  $c->{writing} = 1;
  my $bytes = $ws->server_write;
  my $fail  = sub { $self->_finish($c) };

  my $promise;
  while (my $frame = parse_frame \$bytes, length $bytes) {
    my ($compressed, $op, $payload) = @$frame[1, 4, 5];
    $promise->catch($fail) if $promise;

    if ($op == WS_CLOSE) {
      my $close = {type => 'websocket.close'};
      @$close{qw(code reason)} = (unpack('n', substr($payload, 0, 2, '')), $payload) if length $payload >= 2;
      $promise = $c->{send}->($close);
    }

    # Ping and pong are up to the server
    elsif ($op == WS_TEXT || $op == WS_BINARY) {

      # Messages sent before the handshake might have been compressed already
      $payload = _inflate($payload) if $compressed;
      $promise = $c->{send}->({type => 'websocket.send', ($op == WS_TEXT ? 'text' : 'binary') => $payload});
    }
  }

  # Nothing left to write
  unless ($promise) {
    $c->{writing} = 0;
    return $ws->is_finished ? $self->_finish($c) : undef;
  }

  $promise->then(sub { $c->{writing} = 0; $self->_frames($c) }, $fail);

  # Returning the promise would chain it to the previous one
  return undef;
}

sub _headers {
  my $headers = shift;
  my @headers;
  for my $name (@{$headers->names}) { push @headers, $name, $_ for @{$headers->every_header($name)} }
  return \@headers;
}

sub _inflate {
  my $payload = shift;
  Compress::Raw::Zlib::Inflate->new(WindowBits => -15)->inflate(($payload .= "\x00\x00\xff\xff"), my $out);
  return $out;
}

sub _messages {
  my ($self, $c) = @_;
  $c->{receive}->()->then(sub {
    my $event = shift;
    return unless my $ws = $c->{ws};

    # Nothing can be sent anymore
    if ($event->{type} eq 'websocket.disconnect') {
      delete $c->{ws};
      my $code    = $event->{code};
      my $payload = defined $code ? pack('n', $code) . ($event->{reason} // '') : '';
      $ws->server_read(build_frame 0, 1, 0, 0, 0, WS_CLOSE, $payload);
      $ws->closed;
      return $self->_finish($c);
    }

    # No more messages are received until this one has been handled
    my @message = exists $event->{text} ? (WS_TEXT, $event->{text}) : (WS_BINARY, $event->{binary});
    $ws->server_read(build_frame 0, 1, 0, 0, 0, @message);
    $ws->has_message ? $ws->once(continue => sub { $self->_messages($c) }) : $self->_messages($c);
  });

  # Returning the promise would chain it to the previous one
  return undef;
}

sub _read {
  my ($self, $c) = @_;
  $c->{receive}->()->then(sub {
    my $event = shift;
    return $self->_finish($c) if $event->{type} eq 'http.disconnect';

    my $req = $c->{tx}->req;
    $req->parse($req->content->is_chunked ? _chunk($c, $event) : $event->{body} // '');
    $req->is_finished ? $self->_request($c) : $self->_read($c);
  });

  # Returning the promise would chain it to the previous one
  return undef;
}

sub _request {
  my ($self, $c) = @_;

  my $tx  = $c->{tx};
  my $req = $tx->req;
  $tx->on(resume => sub { $c->{resumed} = 1; $self->_write($c) });

  # Bad requests never reach the application (unless a limit has been exceeded, then all headers are available)
  $c->{writing} = 1;
  if ($req->error && !$req->is_limit_exceeded) { $tx->res->code(400) and $tx->resume }
  else                                         { $self->emit(request => $c->{ws} // $tx) }

  # Nothing is written before the application has returned
  $c->{writing} = 0;
  $self->_write($c) if $c->{resumed};

  # Wait for the client to disconnect (the rest of a request body that is too large is never received)
  if    ($c->{ws})                             { $self->_messages($c) }
  elsif ($c->{tx} && !$req->is_limit_exceeded) { $self->_disconnect($c) }
}

sub _write {
  my ($self, $c) = @_;

  # Protect from resume event recursion, and wait for the server to catch up
  return if $c->{writing} || !(my $tx = $c->{tx});
  my $res = $tx->res;
  return $self->_accept($c) if $c->{ws} && !$c->{started} && ($res->code // 404) == 101;
  $c->{writing} = 1;
  my $fail = $c->{open} ? undef : sub { $self->_finish($c) };

  # Response start
  unless ($c->{started}++) {
    my $start = {type => 'http.response.start', status => $res->code // 404};
    $start->{headers} = _headers($res->fix_headers->headers);
    my $promise = $c->{send}->($start);
    $promise->catch($fail) if $fail;
    $c->{offset} = 0;
  }

  # No data yet, wait for the next resume event
  my $content = $res->content;
  my $chunk   = $tx->is_empty ? '' : $res->get_body_chunk($c->{offset});
  return $c->{writing} = 0 unless defined $chunk;

  # Never more than announced, since files might still be growing
  my $chunked = $content->is_chunked;
  my ($len) = $chunked ? () : ($res->headers->content_length // '') =~ /^(\d+)$/;
  $chunk = substr $chunk, 0, $len - $c->{offset} if defined $len;
  $c->{offset} += length $chunk;
  my $finished = !length $chunk || (!$content->is_dynamic && $c->{offset} >= $res->body_size);

  # The server takes care of chunked transfer encoding
  $chunk = _dechunk($chunk) if $chunked;
  my $body    = {type => 'http.response.body', body => $chunk, more_body => $finished ? 0 : 1};
  my $promise = $c->{send}->($body);
  if ($finished) {
    $promise->catch($fail) if $fail;
    $res->finish;
    return $self->_finish($c);
  }

  $promise->then(sub { $c->{writing} = 0; $self->_write($c) }, sub { $self->_finish($c) });

  # Returning the promise would chain it to the previous one
  return undef;
}

1;

=encoding utf8

=head1 NAME

Mojo::Server::MSGI - MSGI server

=head1 SYNOPSIS

  use Mojo::Server::MSGI;

  my $msgi = Mojo::Server::MSGI->new;
  $msgi->unsubscribe('request')->on(request => sub ($msgi, $tx) {

    # Request
    my $method = $tx->req->method;
    my $path   = $tx->req->url->path;

    # Response
    $tx->res->code(200);
    $tx->res->headers->content_type('text/plain');
    $tx->res->body("$method request for $path!");

    # Resume transaction
    $tx->resume;
  });
  my $app = $msgi->to_msgi_app;

=head1 DESCRIPTION

L<Mojo::Server::MSGI> allows L<Mojolicious> applications to run on all MSGI compatible servers, with support for
streaming, Server-Sent Events and WebSockets. Note that this module is B<EXPERIMENTAL> and might change without
warning!

Since the server takes care of the WebSocket protocol, custom frames, like pings sent with
L<Mojo::Transaction::WebSocket/"send">, are not supported.

See L<Mojolicious::Guides::MSGI> for more.

=head1 EVENTS

L<Mojo::Server::MSGI> inherits all events from L<Mojo::Server>.

=head1 ATTRIBUTES

L<Mojo::Server::MSGI> inherits all attributes from L<Mojo::Server>.

=head1 METHODS

L<Mojo::Server::MSGI> inherits all methods from L<Mojo::Server> and implements the following new ones.

=head2 run

  my $promise = $msgi->run($scope, $receive, $send);

Run MSGI.

=head2 to_msgi_app

  my $app = $msgi->to_msgi_app;

Turn L<Mojolicious> application into MSGI application.

=head1 SEE ALSO

L<Mojolicious>, L<Mojolicious::Guides>, L<https://mojolicious.org>.

=cut
