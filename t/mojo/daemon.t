use Mojo::Base -strict;

BEGIN {
  $ENV{MOJO_NO_TLS}  = 1;
  $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll';
}

use Test::More;
use IO::Socket::INET;
use Mojo::File qw(curfile path tempfile);
use Mojo::IOLoop;
use Mojo::Promise;
use Mojo::Log;
use Mojo::Server::Daemon;
use Mojo::UserAgent;
use Mojo::WebSocket qw(WS_TEXT build_frame);
use Mojolicious;

package TestApp;
use Mojo::Base 'Mojolicious';

sub handler {
  my ($self, $tx) = @_;
  $tx->res->code(200);
  $tx->res->body('Hello TestApp!');
  $tx->resume;
}

package main;

subtest 'Minimal application' => sub {
  my $ua = Mojo::UserAgent->new;
  $ua->server->app(TestApp->new);
  my $tx = $ua->get('/');
  is $tx->res->code, 200,              'right status';
  is $tx->res->body, 'Hello TestApp!', 'right content';
};

subtest 'Timeouts' => sub {
  is(Mojo::Server::Daemon->new->inactivity_timeout, 30, 'right value');
  local $ENV{MOJO_INACTIVITY_TIMEOUT} = 25;
  is(Mojo::Server::Daemon->new->inactivity_timeout, 25, 'right value');
  $ENV{MOJO_INACTIVITY_TIMEOUT} = 0;
  is(Mojo::Server::Daemon->new->inactivity_timeout, 0, 'right value');
  is(Mojo::Server::Daemon->new->keep_alive_timeout, 5, 'right value');
  local $ENV{MOJO_KEEP_ALIVE_TIMEOUT} = 25;
  is(Mojo::Server::Daemon->new->keep_alive_timeout, 25, 'right value');
  $ENV{MOJO_KEEP_ALIVE_TIMEOUT} = 0;
  is(Mojo::Server::Daemon->new->keep_alive_timeout, 0, 'right value');
};

subtest 'Listen' => sub {
  is_deeply(Mojo::Server::Daemon->new->listen, ['http://*:3000'], 'right value');
  local $ENV{MOJO_LISTEN} = 'http://127.0.0.1:8080';
  is_deeply(Mojo::Server::Daemon->new->listen, ['http://127.0.0.1:8080'], 'right value');
  $ENV{MOJO_LISTEN} = 'http://*:80,https://*:443';
  is_deeply(Mojo::Server::Daemon->new->listen, ['http://*:80', 'https://*:443'], 'right value');
};

subtest 'Reverse proxy' => sub {
  ok !Mojo::Server::Daemon->new->reverse_proxy, 'no reverse proxy';
  local $ENV{MOJO_REVERSE_PROXY} = 1;
  ok !!Mojo::Server::Daemon->new->reverse_proxy, 'reverse proxy';
};

subtest 'Config' => sub {
  my $app = Mojolicious->new;
  is $app->config('foo'), undef, 'no value';
  is_deeply $app->config(foo => 'bar')->config, {foo => 'bar'}, 'right value';
  is $app->config('foo'), 'bar', 'right value';
  delete $app->config->{foo};
  is $app->config('foo'), undef, 'no value';
  $app->config(foo => 'bar', baz => 'yada');
  is $app->config({test => 23})->config->{test}, 23, 'right value';
  is_deeply $app->config, {foo => 'bar', baz => 'yada', test => 23}, 'right value';
};

subtest 'Loading' => sub {
  my $daemon = Mojo::Server::Daemon->new;
  my $path   = curfile->sibling('lib', '..', 'lib', 'myapp.pl');
  is ref $daemon->load_app($path),      'Mojolicious::Lite', 'right reference';
  is $daemon->app->config('script'),    path($path)->to_abs, 'right script name';
  is ref $daemon->build_app('TestApp'), 'TestApp',           'right reference';
  is ref $daemon->app,                  'TestApp',           'right reference';
};

subtest 'Load broken app' => sub {
  my $bin = curfile->dirname;
  eval { Mojo::Server::Daemon->new->load_app("$bin/lib/Mojo/LoaderTest/A.pm") };
  like $@, qr/did not return an application object/, 'right error';
  eval { Mojo::Server::Daemon->new->load_app("$bin/lib/Mojo/LoaderException.pm") };
  like $@, qr/Missing right curly or square bracket/, 'right error';
  like $@, qr/^Can't load application/,               'right error';
};

subtest 'Load app using module_true' => sub {
  plan skip_all => 'module_true feature requires perl 5.38' if $] < 5.038;
  my $daemon = Mojo::Server::Daemon->new;
  my $path   = curfile->sibling('lib', '..', 'lib', 'myapp-module-true.pl');
  my $app    = eval { $daemon->load_app($path) };
  is $@,       '',                  'no error loading app';
  is ref $app, 'Mojolicious::Lite', 'right reference';
};

subtest 'Load missing application class' => sub {
  eval { Mojo::Server::Daemon->new->build_app('Mojo::DoesNotExist') };
  like $@, qr/^Can't find application class "Mojo::DoesNotExist" in \@INC/, 'right error';
};

subtest 'Invalid listen location' => sub {
  eval { Mojo::Server::Daemon->new(listen => ['fail'])->start };
  like $@, qr/Invalid listen location/, 'right error';
};

subtest 'Transaction' => sub {
  my $app = Mojolicious->new;
  isa_ok $app->build_tx, 'Mojo::Transaction::HTTP', 'right transaction';
};

my $app = Mojolicious->new;
my $ua  = Mojo::UserAgent->new(ioloop => Mojo::IOLoop->singleton);

subtest 'Moniker' => sub {
  is $ua->server->app($app)->app->moniker, 'mojolicious', 'right moniker';
};

# Silence
$app->log->level('fatal');

$app->routes->post(
  '/chunked' => sub {
    my $c = shift;

    my $params = $c->req->params->to_hash;
    my @chunks;
    for my $key (sort keys %$params) { push @chunks, $params->{$key} }

    my $cb = sub {
      my $c     = shift;
      my $chunk = shift @chunks || '';
      $c->write_chunk($chunk, $chunk ? __SUB__ : ());
    };
    $c->$cb;
  }
);

my ($local_address, $local_port, $remote_address, $remote_port);
$app->routes->post(
  '/upload' => sub {
    my $c = shift;
    $local_address  = $c->tx->local_address;
    $local_port     = $c->tx->local_port;
    $remote_address = $c->tx->remote_address;
    $remote_port    = $c->tx->remote_port;
    $c->render(data => $c->req->upload('file')->slurp);
  }
);

$app->routes->any(
  '/port' => sub {
    my $c = shift;
    $c->render(text => $c->req->url->to_abs->port);
  }
);

$app->routes->any(
  '/timeout' => sub {
    my $c  = shift;
    my $id = $c->tx->connection;
    $c->res->headers->header('X-Connection-ID' => $id);
    $c->render(text => Mojo::IOLoop->stream($id)->timeout);
  }
);

$app->routes->get(
  '/large_headers' => sub {
    my $c = shift;
    $c->res->headers->header("X-Test-$_" => 'a' x 8000) for 1 .. 20;
    $c->render(text => 'Large!');
  }
);

$app->routes->any('/*whatever' => {text => 'Whatever!'});

subtest 'Normal request' => sub {
  my $tx = $ua->get('/normal/');
  ok $tx->keep_alive, 'will be kept alive';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
};

subtest 'Headers larger than a single chunk' => sub {
  my $tx = $ua->get('/large_headers');
  ok $tx->keep_alive, 'will be kept alive';
  is $tx->res->code,                         200,        'right status';
  is $tx->res->headers->header('X-Test-1'),  'a' x 8000, 'right "X-Test-1" value';
  is $tx->res->headers->header('X-Test-20'), 'a' x 8000, 'right "X-Test-20" value';
  is $tx->res->body,                         'Large!',   'right content';
};

subtest 'Keep-alive request' => sub {
  my $tx = $ua->get('/normal/');
  ok $tx->keep_alive, 'will be kept alive';
  ok $tx->kept_alive, 'was kept alive';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
};

subtest 'Non-keep-alive request' => sub {
  my $tx = $ua->get('/close/' => {Connection => 'close'});
  ok !$tx->keep_alive, 'will not be kept alive';
  ok $tx->kept_alive,  'was kept alive';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
};

subtest 'Second non-keep-alive request' => sub {
  my $tx = $ua->get('/close/' => {Connection => 'close'});
  ok !$tx->keep_alive, 'will not be kept alive';
  ok !$tx->kept_alive, 'was not kept alive';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
};

subtest 'HTTP/1.0 request' => sub {
  my $tx = $ua->build_tx(GET => '/normal/');
  $tx->req->version('1.0');
  $tx = $ua->start($tx);
  ok !$tx->keep_alive, 'will not be kept alive';
  is $tx->res->version, '1.1',       'right version';
  is $tx->res->code,    200,         'right status';
  is $tx->res->body,    'Whatever!', 'right content';
};

subtest 'POST request' => sub {
  my $tx = $ua->post('/fun/' => {Expect => 'fun'} => 'foo bar baz' x 128);
  ok defined $tx->connection, 'has connection id';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
};

subtest 'Concurrent requests' => sub {
  my $tx = $ua->post('/fun/' => {Expect => 'fun'} => 'foo bar baz' x 128);
  my ($tx2, $tx3);
  Mojo::Promise->all(
    $ua->get_p('/concurrent1/'),
    $ua->post_p('/concurrent2/' => {Expect => 'fun'} => 'bar baz foo' x 128),
    $ua->get_p('/concurrent3/')
  )->then(sub {
    ($tx, $tx2, $tx3) = map { $_->[0] } @_;
  })->wait;
  ok $tx->is_finished, 'transaction is finished';
  is $tx->res->body, 'Whatever!', 'right content';
  ok !$tx->error,       'no error';
  ok $tx2->is_finished, 'transaction is finished';
  is $tx2->res->body, 'Whatever!', 'right content';
  ok !$tx2->error,      'no error';
  ok $tx3->is_finished, 'transaction is finished';
  is $tx3->res->body, 'Whatever!', 'right content';
  ok !$tx3->error, 'no error';
};

subtest 'Form with chunked response' => sub {
  my %params;
  for my $i (1 .. 10) { $params{"test$i"} = $i }
  my $result = '';
  for my $key (sort keys %params) { $result .= $params{$key} }
  my $tx = $ua->post('/chunked' => form => \%params);
  is $tx->res->code, 200,     'right status';
  is $tx->res->body, $result, 'right content';
};

subtest 'Upload' => sub {
  my $result = '';
  my $tx     = $ua->post('/upload' => form => {file => {content => $result}});
  is $tx->res->code, 200,     'right status';
  is $tx->res->body, $result, 'right content';
  ok $tx->local_address,           'has local address';
  ok $tx->local_port > 0,          'has local port';
  ok $tx->original_remote_address, 'has original remote address';
  ok $tx->remote_address,          'has remote address';
  ok $tx->remote_port > 0,         'has remote port';
  ok $local_address,               'has local address';
  ok $local_port > 0,              'has local port';
  ok $remote_address,              'has remote address';
  ok $remote_port > 0,             'has remote port';
};

subtest 'Timeout' => sub {
  my $tx = $ua->get('/timeout');
  ok $tx->keep_alive, 'will be kept alive';
  is $tx->res->code, 200, 'right status';
  is $tx->res->body, 30,  'inactivity timeout was used for the request';
  is(Mojo::IOLoop->stream($tx->res->headers->header('X-Connection-ID'))->timeout,
    5, 'keep-alive timeout was assigned after the request');
};

subtest 'Pipelined' => sub {
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1});
  my $port   = $daemon->start->ports->[0];
  is $daemon->app->moniker, 'mojo_hello_world', 'right moniker';
  my $buffer = '';
  my $id;
  $id = Mojo::IOLoop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(
        read => sub {
          my ($stream, $chunk) = @_;
          $buffer .= $chunk;
          Mojo::IOLoop->remove($id) and Mojo::IOLoop->stop if $buffer =~ s/ is working!.*is working!$//gs;
        }
      );
      $stream->write("GET /pipeline1/ HTTP/1.1\x0d\x0a"
          . "Content-Length: 0\x0d\x0a\x0d\x0a"
          . "GET /pipeline2/ HTTP/1.1\x0d\x0a"
          . "Content-Length: 0\x0d\x0a\x0d\x0a");
    }
  );
  Mojo::IOLoop->start;
  like $buffer, qr/Mojo$/, 'transactions were pipelined';
};

subtest 'Pipelined with invalid header' => sub {
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1});
  my $port   = $daemon->start->ports->[0];
  my $buffer = '';
  Mojo::IOLoop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(read  => sub { $buffer .= pop });
      $stream->on(close => sub { Mojo::IOLoop->stop });
      $stream->write("GET /pipeline1/ HTTP/1.1\x0d\x0a \x0d\x0aGET /pipeline2/ HTTP/1.1\x0d\x0a\x0d\x0a");
    }
  );
  Mojo::IOLoop->start;
  my @responses = $buffer =~ /(HTTP\/1\.1 \d+)/g;
  is scalar @responses, 1, 'one response';
  like $buffer, qr/Connection: close/, 'connection has been closed';
};

subtest 'Pipelined with chunked HTTP/1.0 request' => sub {
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1});
  my $port   = $daemon->start->ports->[0];
  my @requests;
  $daemon->on(request => sub { my $req = pop->req; push @requests, [$req->url->path->to_string, $req->body] });
  my $closed;
  Mojo::IOLoop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { $closed++; Mojo::IOLoop->stop });
      $stream->write(
            "POST /pipeline1/ HTTP/1.0\x0d\x0aConnection: keep-alive\x0d\x0aTransfer-Encoding: chunked\x0d\x0a\x0d\x0a"
          . "3\x0d\x0aabc\x0d\x0a0\x0d\x0a\x0d\x0aGET /pipeline2/ HTTP/1.1\x0d\x0a\x0d\x0a");
    }
  );
  my $timer = Mojo::IOLoop->timer(3 => sub { Mojo::IOLoop->stop });
  Mojo::IOLoop->start;
  Mojo::IOLoop->remove($timer);
  is_deeply \@requests, [['/pipeline1/', 'abc']], 'one request';
  ok $closed, 'connection has been closed';
};

subtest 'Too much pipelined data' => sub {
  local $ENV{MOJO_MAX_LEFTOVER_SIZE} = 1024;
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1})->unsubscribe('request');
  my $port   = $daemon->start->ports->[0];
  my $write  = sub {
    my $data = shift;
    my ($buffer, $closed) = ('');
    Mojo::IOLoop->client(
      {port => $port} => sub {
        my ($loop, $err, $stream) = @_;
        $stream->on(read  => sub { $buffer .= pop });
        $stream->on(close => sub { $closed++; Mojo::IOLoop->stop });
        $stream->write($data);
      }
    );
    my $timer = Mojo::IOLoop->timer(3 => sub { Mojo::IOLoop->stop });
    Mojo::IOLoop->start;
    Mojo::IOLoop->remove($timer);
    return $buffer, $closed;
  };

  subtest 'HTTP' => sub {
    my $data = "GET /pipeline1/ HTTP/1.1\x0d\x0a\x0d\x0a" . "GET /pipeline2/ HTTP/1.1\x0d\x0a\x0d\x0a" x 7000;
    my @requests;
    $daemon->on(
      request => sub {
        my ($daemon, $tx) = @_;
        push @requests, $tx->req->url->path->to_string;
        $tx->res->code(200);
        $tx->res->body('Works!');
        return $tx->resume if @requests > 1;

        # Everything has to arrive before the response is sent
        Mojo::IOLoop->stream($tx->connection)->on(read => sub { $tx->resume if shift->bytes_read == length $data });
      }
    );
    my ($buffer, $closed) = $write->($data);
    $daemon->unsubscribe('request');
    is_deeply \@requests, ['/pipeline1/'], 'one request';
    like $buffer, qr/^HTTP\/1\.1 200 OK.*Works!$/s, 'right response';
    ok $closed, 'connection has been closed';
  };

  subtest 'WebSocket' => sub {
    my $data
      = "GET / HTTP/1.1\x0d\x0a"
      . "Connection: Upgrade\x0d\x0a"
      . "Upgrade: websocket\x0d\x0a"
      . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\x0d\x0a"
      . "Sec-WebSocket-Version: 13\x0d\x0a\x0d\x0a"
      . build_frame(1, 1, 0, 0, 0, WS_TEXT, 'test') x 20000;
    my ($messages, @finish) = (0);
    $daemon->on(
      request => sub {
        my ($daemon, $ws) = @_;
        $ws->on(message => sub { $messages++ });
        $ws->on(finish  => sub { push @finish, $_[1] });
        $ws->handshake->res->code(101);

        # Everything has to arrive before the response is sent
        Mojo::IOLoop->stream($ws->connection)
          ->on(read => sub { $ws->handshake->resume if shift->bytes_read == length $data });
      }
    );
    my ($buffer, $closed) = $write->($data);
    like $buffer, qr/^HTTP\/1\.1 101 Switching Protocols/, 'right response';
    is $messages, 0, 'no messages';
    is_deeply \@finish, [1006], 'WebSocket has been closed';
    ok $closed, 'connection has been closed';
  };
};

subtest 'Chunked HTTP/1.0 response' => sub {
  my $tx = Mojo::Transaction::HTTP->new;
  $tx->res->parse("HTTP/1.0 200 OK\x0d\x0aConnection: keep-alive\x0d\x0aContent-Length: 3\x0d\x0a\x0d\x0aabc");
  ok $tx->keep_alive, 'will be kept alive';

  $tx = Mojo::Transaction::HTTP->new;
  $tx->res->parse("HTTP/1.0 200 OK\x0d\x0aConnection: keep-alive\x0d\x0aTransfer-Encoding: chunked\x0d\x0a\x0d\x0a");
  ok !$tx->keep_alive, 'will not be kept alive';
  $tx->res->parse("3\x0d\x0aabc\x0d\x0a0\x0d\x0a\x0d\x0a");
  ok $tx->res->is_finished, 'response is finished';
  is $tx->res->body, 'abc', 'right content';
  ok !$tx->keep_alive, 'will not be kept alive';
};

subtest 'Empty lines between requests' => sub {
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1});
  my $port   = $daemon->start->ports->[0];
  my $buffer = '';
  Mojo::IOLoop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(read  => sub { $buffer .= pop });
      $stream->on(close => sub { Mojo::IOLoop->stop });
      $stream->write("GET /1 HTTP/1.1\x0d\x0a\x0d\x0a");
      Mojo::IOLoop->timer(0.25 => sub { $stream->write("\x0d\x0a") });
      Mojo::IOLoop->timer(0.5  => sub { $stream->write("GET /2 HTTP/1.1\x0d\x0aConnection: close\x0d\x0a\x0d\x0a") });
    }
  );
  Mojo::IOLoop->start;
  my @responses = $buffer =~ /(HTTP\/1\.1 \d+)/g;
  is_deeply \@responses, ['HTTP/1.1 200', 'HTTP/1.1 200'], 'two successful responses';
};

subtest 'Bad requests' => sub {
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1});
  $daemon->app->max_request_size(1024);
  my $port = $daemon->start->ports->[0];
  my @requests;
  $daemon->on(request => sub { push @requests, pop->req->url->path->to_string });
  my $request = sub {
    my $request = shift;
    my $buffer  = '';
    Mojo::IOLoop->client(
      {port => $port} => sub {
        my ($loop, $err, $stream) = @_;
        $stream->on(read  => sub { $buffer .= pop });
        $stream->on(close => sub { Mojo::IOLoop->stop });
        $stream->write($request);
      }
    );
    Mojo::IOLoop->start;
    return $buffer;
  };

  subtest 'Too many headers' => sub {
    my $buffer = $request->("GET /headers HTTP/1.1\x0d\x0a" . ("X-Test: 1\x0d\x0a" x 100) . "\x0d\x0a");
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Invalid header' => sub {
    my $buffer = $request->("GET /invalid HTTP/1.1\x0d\x0a \x0d\x0a");
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Ambiguous framing' => sub {
    my $buffer
      = $request->("POST /framing HTTP/1.1\x0d\x0aContent-Length: 1\x0d\x0aContent-Length: 2\x0d\x0a\x0d\x0aab");
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Invalid start-line' => sub {
    my $buffer = $request->("GET /start-line\x0d\x0a\x0d\x0a");
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Start-line too long' => sub {
    my $buffer = $request->("GET /@{['a' x 8192]} HTTP/1.1\x0d\x0a\x0d\x0a");
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Body too large with invalid header' => sub {
    my $buffer
      = $request->("POST /invalid HTTP/1.1\x0d\x0a \x0d\x0aContent-Length: 2048\x0d\x0a\x0d\x0a" . ('a' x 2048));
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Body too large with ambiguous framing' => sub {
    my $head   = "POST /framing HTTP/1.1\x0d\x0aContent-Length: 2048\x0d\x0aTransfer-Encoding: chunked\x0d\x0a\x0d\x0a";
    my $buffer = $request->("${head}800\x0d\x0a" . ('a' x 2048));
    like $buffer, qr/^HTTP\/1\.1 400 Bad Request/, 'right status';
    like $buffer, qr/Connection: close/,           'connection has been closed';
    is_deeply \@requests, [], 'application has not been reached';
  };

  subtest 'Custom error' => sub {
    $daemon->app->hook(
      after_build_tx => sub {
        my $tx = shift;
        $tx->req->content->on(body => sub { $tx->req->error({message => 'Custom error'}) });
      }
    );
    my $buffer = $request->("GET /custom HTTP/1.1\x0d\x0a\x0d\x0a");
    like $buffer, qr/^HTTP\/1\.1 200 OK/, 'right status';
    like $buffer, qr/Connection: close/,  'connection has been closed';
    is_deeply \@requests, ['/custom'], 'application has been reached';
    @requests = ();
  };

  subtest 'Body too large' => sub {
    my $buffer = $request->("POST /body HTTP/1.1\x0d\x0aContent-Length: 2048\x0d\x0a\x0d\x0a" . ('a' x 2048));
    like $buffer, qr/^HTTP\/1\.1 200 OK/, 'right status';
    like $buffer, qr/Connection: close/,  'connection has been closed';
    is_deeply \@requests, ['/body'], 'application has been reached';
  };
};

subtest 'Headers built before the body has been received' => sub {
  my $daemon = Mojo::Server::Daemon->new({listen => ['http://127.0.0.1'], silent => 1});
  $daemon->app->hook(
    after_build_tx => sub {
      my $tx = shift;
      $tx->req->content->on(body => sub { $tx->req->build_headers });
    }
  );
  my $port = $daemon->start->ports->[0];
  my @requests;
  $daemon->on(request => sub { push @requests, pop->req->url->path->to_string });
  my $body = "GET /body HTTP/1.1\x0d\x0a\x0d\x0a";
  my $head = "POST /upload HTTP/1.1\x0d\x0aContent-Length: @{[length $body]}\x0d\x0a\x0d\x0a";
  my $next = "GET /next HTTP/1.1\x0d\x0aConnection: close\x0d\x0a\x0d\x0a";
  Mojo::IOLoop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { Mojo::IOLoop->stop });
      $stream->write("$head$body$next");
    }
  );
  Mojo::IOLoop->start;
  is_deeply \@requests, ['/upload', '/next'], 'body has not been handled as another request';
};

subtest 'Body does not match "Content-Length"' => sub {
  my $file = tempfile;
  my $app  = Mojolicious->new;
  $app->log->level('fatal');
  my $change;
  $app->routes->get(
    '/file' => sub {
      my $c = shift;
      $c->reply->file($file->spew('a' x 300000));
      $c->res->on(progress => sub { $change->() if $_[1] eq 'body' && $_[2] == 131072 });
    }
  );
  $app->routes->get(
    '/dynamic' => sub {
      my $c = shift;
      $c->res->headers->content_length(5);
      $c->write($c->param('body') => sub { shift->finish });
    }
  );
  my $daemon = Mojo::Server::Daemon->new(app => $app, listen => ['http://127.0.0.1'], silent => 1)->start;
  my $port   = $daemon->ports->[0];
  my $get    = sub {
    my $path   = shift;
    my $buffer = '';
    my $next   = "GET /next HTTP/1.1\x0d\x0aConnection: close\x0d\x0a\x0d\x0a";
    Mojo::IOLoop->client(
      {port => $port} => sub {
        my ($loop, $err, $stream) = @_;
        $stream->on(read  => sub { $buffer .= pop });
        $stream->on(close => sub { Mojo::IOLoop->stop });
        $stream->write("GET $path HTTP/1.1\x0d\x0a\x0d\x0a$next");
      }
    );
    Mojo::IOLoop->start;
    my ($body) = $buffer =~ /\x0d\x0a\x0d\x0a(.*?)(?=HTTP\/|\z)/s;
    return ($body, $buffer =~ /404 Not Found/ ? 1 : 0);
  };

  subtest 'File is growing' => sub {
    $change = sub { $file->spew('a' x 300000 . 'b' x 100) };
    my ($body, $next) = $get->('/file');
    ok $body eq 'a' x 300000, 'right content';
    ok $next,                 'connection has been kept alive';
  };

  subtest 'File is shrinking' => sub {
    $change = sub { truncate "$file", 200000 };
    my ($body, $next) = $get->('/file');
    ok $body eq 'a' x 200000, 'right content';
    ok !$next,                'connection has been closed';
  };

  subtest 'Dynamic content' => sub {
    is_deeply [$get->('/dynamic?body=Hello')],  ['Hello', 1], 'right content and connection has been kept alive';
    is_deeply [$get->('/dynamic?body=Hello!')], ['Hello', 1], 'right content and connection has been kept alive';
    is_deeply [$get->('/dynamic?body=Hell')],   ['Hell',  0], 'right content and connection has been closed';
  };
};

subtest 'Throttling' => sub {
  my $daemon = Mojo::Server::Daemon->new(app => $app, listen => ['http://127.0.0.1'], max_clients => 23, silent => 1);
  is scalar @{$daemon->acceptors},               0,  'no active acceptors';
  is scalar @{$daemon->start->start->acceptors}, 1,  'one active acceptor';
  is $daemon->ioloop->max_connections,           23, 'right value';
  my $id = $daemon->acceptors->[0];
  ok !!Mojo::IOLoop->acceptor($id), 'acceptor has been added';
  is scalar @{$daemon->stop->acceptors}, 0, 'no active acceptors';
  ok !Mojo::IOLoop->acceptor($id), 'acceptor has been removed';
  is scalar @{$daemon->start->acceptors}, 1, 'one active acceptor';
  $id = $daemon->acceptors->[0];
  ok !!Mojo::IOLoop->acceptor($id), 'acceptor has been added';
  undef $daemon;
  ok !Mojo::IOLoop->acceptor($id), 'acceptor has been removed';
};

subtest 'Single-accept and connection limit' => sub {
  my $loop   = Mojo::IOLoop->new;
  my $daemon = Mojo::Server::Daemon->new(
    app         => $app,
    ioloop      => $loop,
    listen      => ['http://127.0.0.1?single_accept=1'],
    max_clients => 2,
    silent      => 1
  )->start;
  my $acceptor = $loop->acceptor($daemon->acceptors->[0]);
  my @accepting;
  $acceptor->on(
    accept => sub {
      my $acceptor = shift;
      $loop->next_tick(sub {
        push @accepting, $acceptor->is_accepting;
        shift->stop if @accepting == 2;
      });
    }
  );
  $loop->client({port => $acceptor->port} => sub { }) for 1 .. 2;
  $loop->start;
  ok $accepting[0],  'accepting connections';
  ok !$accepting[1], 'connection limit reached';
};

subtest 'Destroy daemon while writing' => sub {
  my $loop = Mojo::IOLoop->new;
  my $app  = Mojolicious->new;
  $app->log->level('fatal');
  my ($daemon, $finished);
  $app->hook(
    after_build_tx => sub {
      shift->on(finish => sub { $finished++ });
    }
  );
  $app->routes->get(
    '/' => sub {
      my $c = shift;
      $c->render(text => 'x' x 1_000_000);
      undef $daemon;
    }
  );
  $daemon = Mojo::Server::Daemon->new(app => $app, ioloop => $loop, listen => ['http://127.0.0.1'], silent => 1)->start;
  my $port = $loop->acceptor($daemon->acceptors->[0])->port;

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  my ($closed, $timeout);
  $loop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { $closed++; $loop->stop });
      $stream->on(read  => sub { });
      $stream->write("GET / HTTP/1.1\x0d\x0aConnection: close\x0d\x0a\x0d\x0a");
    }
  );
  $loop->timer(5 => sub { $timeout++; shift->stop });
  $loop->start;
  ok $closed,   'connection has been closed';
  ok !$timeout, 'no timeout';
  ok $finished, 'transaction has been finished';
  is_deeply [grep {/I\/O watcher failed/} @warnings], [], 'no exceptions';
};

subtest 'Connection closed before WebSocket handshake response' => sub {
  my $loop = Mojo::IOLoop->new;
  my $app  = Mojolicious->new;
  $app->log->level('fatal');
  my @finish;
  $app->routes->websocket(
    '/' => sub {
      my $c = shift->render_later;
      $c->tx->on(
        finish => sub {
          my ($ws, $code) = @_;
          push @finish, $code;
          $loop->stop;
        }
      );
    }
  );
  my $daemon = Mojo::Server::Daemon->new(app => $app, ioloop => $loop, listen => ['http://127.0.0.1'], silent => 1);
  my $port   = $loop->acceptor($daemon->start->acceptors->[0])->port;
  $loop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->write("GET / HTTP/1.1\x0d\x0a"
          . "Connection: Upgrade\x0d\x0a"
          . "Upgrade: websocket\x0d\x0a"
          . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\x0d\x0a"
          . "Sec-WebSocket-Version: 13\x0d\x0a\x0d\x0a" => sub { shift->close });
    }
  );
  $loop->timer(5 => sub { shift->stop });
  $loop->start;
  is_deeply \@finish, [1006], 'WebSocket has been closed';
};

subtest 'Request limit' => sub {
  my $daemon = Mojo::Server::Daemon->new(app => $app, listen => ['http://127.0.0.1'], silent => 1)->start;
  my $port   = $daemon->ports->[0];
  is $daemon->max_requests,                  100, 'right value';
  is $daemon->max_requests(2)->max_requests, 2,   'right value';
  my $tx = $ua->get("http://127.0.0.1:$port/keep_alive/1");
  ok $tx->keep_alive, 'will be kept alive';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
  $tx = $ua->get("http://127.0.0.1:$port/keep_alive/1");
  ok !$tx->keep_alive, 'will not be kept alive';
  is $tx->res->code, 200,         'right status';
  is $tx->res->body, 'Whatever!', 'right content';
};

subtest 'File descriptor' => sub {
  my $listen = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1');
  my $fd     = fileno $listen;
  my $daemon = Mojo::Server::Daemon->new(app => $app, listen => ["http://127.0.0.1?fd=$fd"], silent => 1)->start;
  my $port   = $listen->sockport;
  is $daemon->ports->[0], $port, 'same port';
  my $tx = $ua->get("http://127.0.0.1:$port/port");
  is $tx->res->code, 200,   'right status';
  is $tx->res->body, $port, 'right content';
};

subtest 'No TLS support' => sub {
  eval { Mojo::Server::Daemon->new(listen => ['https://127.0.0.1'], silent => 1)->start };
  like $@, qr/IO::Socket::SSL/, 'right error';
};

subtest 'Abstract methods' => sub {
  eval { Mojo::Server->run };
  like $@, qr/Method "run" not implemented by subclass/, 'right error';
};

done_testing();
