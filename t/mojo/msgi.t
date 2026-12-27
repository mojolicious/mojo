use Mojo::Base -strict;

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

# Promises that keep track of the promises that depend on them
package Mojo::PromiseTest;
use Mojo::Base 'Mojo::Promise';

use Scalar::Util qw(weaken);

my @chained;

sub chained {
  scalar grep {defined} @chained;
}

sub clone {
  my $clone = shift->SUPER::clone;
  weaken($chained[@chained] = $clone);
  return $clone;
}

package main;

use Test::More;
use Mojo::IOLoop;
use Mojo::JSON qw(decode_json);
use Mojo::Promise;
use Mojo::Server::MSGI;
use Mojolicious::Lite;
use Scalar::Util qw(weaken);

# Silence
app->log->level('fatal');

my ($finished, $last) = (0);
app->hook(
  after_build_tx => sub {
    weaken($last = shift);
    $last->on(finish => sub { $finished++ });
  }
);

get '/' => {text => 'Your Mojo is working!'};

any '/params' => sub {
  my $c = shift;
  $c->render(json => $c->req->params->to_hash);
};

get '/proxy' => sub {
  my $c       = shift;
  my $reverse = join ':', map { $_ // '' } $c->tx->remote_address, $c->tx->local_port, $c->req->url->to_abs;
  $c->render(text => $reverse);
};

post '/limit' => sub {
  my $c = shift;
  $c->render(text => $c->req->is_limit_exceeded ? 'too large' : 'ok', status => 413);
};

get '/delayed' => sub {
  my $c = shift;
  Mojo::IOLoop->next_tick(sub { $c->render(text => 'delayed') });
};

get '/write' => sub {
  my $c = shift;
  $c->write(
    'one' => sub {
      shift->write('two' => sub { shift->finish });
    }
  );
};

get '/chunked' => sub {
  my $c = shift;
  $c->write_chunk(
    'one' => sub {
      shift->write_chunk('two' => sub { shift->finish });
    }
  );
};

get '/sse' => sub {
  my $c = shift;
  $c->write_sse({text => 'one'} => sub { shift->write_sse({type => 'test', text => 'two'}) });
};

websocket '/echo' => sub {
  my $c = shift;
  $c->tx->with_protocols('foo', 'bar');
  $c->on(text   => sub { shift->send({text   => 'echo: ' . shift}) });
  $c->on(binary => sub { shift->send({binary => shift}) });
};

websocket '/promises' => sub {
  my $c  = shift;
  my $ws = $c->accept(json => 1, compression => 1);
  $ws->receive_p->then(sub { $ws->send_p({got => shift}) })
    ->then(sub { $ws->receive_p })
    ->then(sub { $ws->finish(4000, shift->{bye}) });
};

websocket '/late' => sub { shift->render_later };

websocket '/early' => sub {
  my $c = shift;
  $c->tx->with_compression;
  $c->send('early');
};

# In-memory MSGI server
my ($app, $slow);

sub scope {
  return {
    type         => 'http',
    msgi         => {version => '1.0'},
    http_version => '1.1',
    method       => 'GET',
    scheme       => 'http',
    path         => '/',
    query_string => '',
    headers      => [host => 'localhost:8080'],
    client       => ['127.0.0.1', 54321],
    server       => ['127.0.0.1', 8080],
    @_
  };
}

sub connect_app {
  my ($scope, @events) = @_;

  my $server  = {sent => [], promises => [], receives => 0};
  my $receive = sub {
    $server->{receives}++;
    my $promise = Mojo::PromiseTest->new;
    @events ? $promise->resolve(shift @events) : push @{$server->{waiting}}, $promise;
    return $promise;
  };
  my $send = sub {
    push @{$server->{sent}}, shift;
    return Mojo::Promise->resolve unless $slow;
    push @{$server->{promises}}, my $promise = Mojo::Promise->new;
    return $promise;
  };
  $server->{event}   = sub { (shift @{$server->{waiting}})->resolve(shift) };
  $server->{promise} = $app->($scope, $receive, $send)->then(sub { $server->{done} = 1 });

  return $server;
}

sub ticks { Mojo::IOLoop->one_tick for 1 .. 10 }

sub headers { +{@{shift->{headers}}} }

subtest 'Reverse proxy' => sub {
  ok !Mojo::Server::MSGI->new->reverse_proxy, 'no reverse proxy';
  local $ENV{MOJO_REVERSE_PROXY} = 1;
  ok !!Mojo::Server::MSGI->new->reverse_proxy, 'reverse proxy';
};

subtest 'Binding' => sub {
  my @server;
  app->hook(before_server_start => sub { push @server, ref shift, shift->mode });
  $app = Mojo::Server::MSGI->new(app => app)->to_msgi_app;
  is_deeply \@server, ['Mojo::Server::MSGI', 'development'], 'hook has been emitted once';
};

subtest 'HTTP' => sub {
  subtest 'Simple' => sub {
    $finished = 0;
    my $server = connect_app(scope());
    is $finished, 1, 'finish event has been emitted';
    my ($start, $body) = @{$server->{sent}};
    is $start->{type},   'http.response.start', 'right type';
    is $start->{status}, 200,                   'right status';
    my $headers = headers($start);
    ok $headers->{Date}, 'has "Date" value';
    is $headers->{'Content-Length'}, 21,                        'right "Content-Length" value';
    is $headers->{'Content-Type'},   'text/html;charset=UTF-8', 'right "Content-Type" value';
    is_deeply $body, {type => 'http.response.body', body => 'Your Mojo is working!', more_body => 0}, 'right event';
    is $server->{receives}, 0, 'no events have been received';
    ticks();
    ok $server->{done}, 'promise has been resolved';
    ok !$last,          'transaction has been destroyed';
  };

  subtest 'Request body' => sub {
    my $scope = scope(
      method       => 'POST',
      path         => '/params',
      query_string => 'lalala=23&bar=baz',
      headers => [host => 'localhost', 'content-length' => 11, 'content-type' => 'application/x-www-form-urlencoded']
    );
    my $server = connect_app(
      $scope,
      {type => 'http.request', body => 'hello=', more_body => 1},
      {type => 'http.request', body => 'world',  more_body => 0}
    );
    ticks();
    my ($start, $body) = @{$server->{sent}};
    is $start->{status}, 200, 'right status';
    is_deeply decode_json($body->{body}), {bar => 'baz', hello => 'world', lalala => 23}, 'right structure';
    is $server->{receives}, 2, 'two events have been received';
  };

  subtest 'Request body in many events' => sub {
    my $scope = scope(
      method  => 'POST',
      path    => '/params',
      headers => [host => 'localhost', 'content-length' => 9, 'content-type' => 'application/x-www-form-urlencoded']
    );
    my $server = connect_app($scope, {type => 'http.request', body => 'a=', more_body => 1});
    ticks();
    my $chained = Mojo::PromiseTest->chained;
    for (1 .. 3) {
      $server->{event}->({type => 'http.request', body => 'a=', more_body => 1});
      ticks();
    }
    is(Mojo::PromiseTest->chained, $chained, 'promises are not chained');
    $server->{event}->({type => 'http.request', body => 'b', more_body => 0});
    ticks();
    is_deeply decode_json($server->{sent}[1]{body}), {a => 'a=a=a=b'}, 'right structure';
  };

  subtest 'Chunked request body' => sub {
    my $scope = scope(
      method  => 'POST',
      path    => '/params',
      headers =>
        [host => 'localhost', 'transfer-encoding' => 'chunked', 'content-type' => 'application/x-www-form-urlencoded']
    );
    my $server = connect_app(
      $scope,
      {type => 'http.request', body => 'hello=', more_body => 1},
      {type => 'http.request', body => 'world',  more_body => 1},
      {type => 'http.request', body => '&a=b',   more_body => 1},
      {type => 'http.request', body => '',       more_body => 0}
    );
    ticks();
    is_deeply decode_json($server->{sent}[1]{body}), {a => 'b', hello => 'world'}, 'right structure';
  };

  subtest 'Addresses and scheme' => sub {
    my $server = connect_app(scope(path => '/proxy', scheme => 'https', query_string => 'a=b'));
    is $server->{sent}[1]{body}, '127.0.0.1:8080:https://localhost:8080/proxy?a=b', 'right content';

    my $proxy   = Mojo::Server::MSGI->new(app => app, reverse_proxy => 1)->to_msgi_app;
    my $headers = [host => 'localhost', 'x-forwarded-for' => '192.0.2.1', 'x-forwarded-proto' => 'https'];
    my @sent;
    $proxy->(
      scope(path => '/proxy', headers => $headers, client => undef, server => undef),
      sub { Mojo::Promise->new },
      sub { push @sent, shift; Mojo::Promise->resolve }
    );
    is $sent[1]{body}, '192.0.2.1::https://localhost/proxy', 'right content';
  };

  subtest 'Bad path' => sub {
    my $server = connect_app(scope(path => '/../params'));
    is $server->{sent}[0]{status}, 400, 'right status';
    is $server->{sent}[1]{body},   '',  'no content';
  };

  subtest 'Limit' => sub {
    local $ENV{MOJO_MAX_MESSAGE_SIZE} = 100;
    my $scope  = scope(method => 'POST', path => '/limit', headers => [host => 'localhost', 'content-length' => 200]);
    my $server = connect_app($scope, {type => 'http.request', body => 'x' x 200, more_body => 0});
    ticks();
    is $server->{sent}[0]{status}, 413,         'right status';
    is $server->{sent}[1]{body},   'too large', 'right content';
    is $server->{receives},        1,           'one event has been received';
  };

  subtest 'HEAD' => sub {
    my $server = connect_app(scope(method => 'HEAD'));
    is headers($server->{sent}[0])->{'Content-Length'}, 21, 'right "Content-Length" value';
    is_deeply $server->{sent}[1], {type => 'http.response.body', body => '', more_body => 0}, 'right event';
  };

  subtest 'Delayed response' => sub {
    my $server = connect_app(scope(path => '/delayed'));
    is_deeply $server->{sent}, [], 'nothing has been sent yet';
    is $server->{receives}, 1, 'waiting for the client to disconnect';
    ticks();
    is $server->{sent}[1]{body}, 'delayed', 'right content';
    ok $server->{done}, 'promise has been resolved';
  };

  subtest 'Dynamic response' => sub {
    my $server = connect_app(scope(path => '/write'));
    ticks();
    my ($start, @body) = @{$server->{sent}};
    is headers($start)->{Connection}, 'close', 'right "Connection" value';
    is_deeply [map { $_->{body} } @body],      ['one', 'two', ''], 'right content';
    is_deeply [map { $_->{more_body} } @body], [1,     1,     0],  'right flags';
  };

  subtest 'Chunked response' => sub {
    my $server = connect_app(scope(path => '/chunked'));
    ticks();
    my ($start, @body) = @{$server->{sent}};
    is $start->{status},                   200,      'right status';
    is join('', map { $_->{body} } @body), 'onetwo', 'right content';
    ok !grep({/\x0d\x0a/} map { $_->{body} } @body), 'no chunked transfer encoding';
    is $body[-1]{more_body}, 0, 'last event';
  };

  subtest 'Backpressure' => sub {
    $slow = 1;
    my $server = connect_app(scope(path => '/write'));
    ticks();
    is scalar @{$server->{sent}}, 2, 'waiting for the server';
    $server->{promises}[-1]->resolve;
    ticks();
    is scalar @{$server->{sent}}, 3, 'waiting for the server again';
    $server->{promises}[-1]->resolve;
    ticks();
    is scalar @{$server->{sent}}, 4, 'all events have been sent';
    ok $server->{done}, 'promise has been resolved';
    $slow = 0;
  };

  subtest 'Server-Sent Events and disconnect' => sub {
    $finished = 0;
    my $server = connect_app(scope(path => '/sse'));
    ticks();
    my ($start, @body) = @{$server->{sent}};
    is headers($start)->{'Content-Type'}, 'text/event-stream', 'right "Content-Type" value';
    is join('', map { $_->{body} } @body), "data: one\x0d\x0a\x0d\x0aevent: test\x0d\x0adata: two\x0d\x0a\x0d\x0a",
      'right content';
    ok !$server->{done}, 'promise has not been resolved';
    is $finished, 0, 'finish event has not been emitted';
    $server->{event}->({type => 'http.disconnect'});
    ticks();
    is $finished, 1, 'finish event has been emitted';
    ok $server->{done}, 'promise has been resolved';
  };

  subtest 'Rejected event' => sub {
    $finished = 0;
    my $server = {sent => 0};
    my $send   = sub { $server->{sent}++ < 2 ? Mojo::Promise->resolve : Mojo::Promise->reject('Connection closed') };
    $app->(scope(path => '/write'), sub { Mojo::Promise->new }, $send)->then(sub { $server->{done} = 1 });
    ticks();
    is $server->{sent}, 3, 'no more events have been sent';
    is $finished,       1, 'finish event has been emitted';
    ok $server->{done}, 'promise has been resolved';
  };

  subtest 'Unsupported scope type' => sub {
    eval {
      $app->(scope(type => 'lifespan'), sub { }, sub { });
    };
    like $@, qr/Unsupported scope type "lifespan"/, 'right error';
  };
};

subtest 'WebSocket' => sub {
  my @handshake = (
    host                     => 'localhost',
    upgrade                  => 'websocket',
    connection               => 'Upgrade',
    'sec-websocket-version'  => 13,
    'sec-websocket-key'      => 'dGhlIHNhbXBsZSBub25jZQ==',
    'sec-websocket-protocol' => 'bar, baz'
  );

  subtest 'Echo' => sub {
    $finished = 0;
    my $server = connect_app(scope(type => 'websocket', path => '/echo', headers => [@handshake]));
    my $accept = shift @{$server->{sent}};
    is $accept->{type},        'websocket.accept', 'right type';
    is $accept->{compression}, 0,                  'no compression';
    is_deeply $accept->{headers}, ['Sec-WebSocket-Protocol', 'bar'], 'right headers';

    $server->{event}->({type => 'websocket.receive', text => "I \xe2\x99\xa5 Mojolicious"});
    ticks();
    is_deeply shift @{$server->{sent}}, {type => 'websocket.send', text => "echo: I \xe2\x99\xa5 Mojolicious"},
      'right event';
    $server->{event}->({type => 'websocket.receive', binary => "\x00\x01"});
    ticks();
    is_deeply shift @{$server->{sent}}, {type => 'websocket.send', binary => "\x00\x01"}, 'right event';

    ok !$server->{done}, 'promise has not been resolved';
    $server->{event}->({type => 'websocket.disconnect', code => 1000, reason => 'bye'});
    ticks();
    is_deeply $server->{sent}, [], 'nothing has been sent after the disconnect';
    is $finished, 1, 'finish event has been emitted';
    ok $server->{done}, 'promise has been resolved';
    undef $server;
    ok !$last, 'transaction has been destroyed';
  };

  subtest 'Many messages' => sub {
    my $server  = connect_app(scope(type => 'websocket', path => '/echo', headers => [@handshake]));
    my $chained = Mojo::PromiseTest->chained;
    for (1 .. 4) {
      $server->{event}->({type => 'websocket.receive', text => 'test'});
      ticks();
    }
    is(Mojo::PromiseTest->chained, $chained, 'promises are not chained');
    is scalar @{$server->{sent}}, 5, 'right number of events';
    $server->{event}->({type => 'websocket.disconnect', code => 1000, reason => ''});
    ticks();
    ok $server->{done}, 'promise has been resolved';
  };

  subtest 'Promises' => sub {
    my @headers = (@handshake, 'sec-websocket-extensions' => 'permessage-deflate');
    my $server  = connect_app(scope(type => 'websocket', path => '/promises', headers => \@headers));
    is $server->{sent}[0]{compression}, 1, 'compression';
    is $server->{receives},             1, 'waiting for the first message';

    $slow = 1;
    $server->{event}->({type => 'websocket.receive', text => '{"hello":"world"}'});
    ticks();
    is_deeply $server->{sent}[1], {type => 'websocket.send', text => '{"got":{"hello":"world"}}'}, 'right event';
    is $server->{receives}, 2, 'waiting for the second message';
    $server->{event}->({type => 'websocket.receive', text => '{"bye":"now"}'});
    ticks();
    is $server->{receives},       2, 'not waiting for more messages yet';
    is scalar @{$server->{sent}}, 2, 'waiting for the server';

    $server->{promises}[-1]->resolve;
    ticks();
    is_deeply $server->{sent}[2], {type => 'websocket.close', code => 4000, reason => 'now'}, 'right event';
    ok !$server->{done}, 'promise has not been resolved';
    $server->{promises}[-1]->resolve;
    ticks();
    ok $server->{done}, 'promise has been resolved';
    $slow = 0;
  };

  subtest 'Message compressed before the handshake' => sub {
    my @headers = (@handshake, 'sec-websocket-extensions' => 'permessage-deflate');
    my $server  = connect_app(scope(type => 'websocket', path => '/early', headers => \@headers));
    is $server->{sent}[0]{compression}, 1, 'compression';
    is_deeply $server->{sent}[1], {type => 'websocket.send', text => 'early'}, 'right event';
  };

  subtest 'Rejected handshake' => sub {
    $finished = 0;
    my $server = connect_app(scope(type => 'websocket', path => '/missing', headers => [@handshake]));
    my ($start, $body) = @{$server->{sent}};
    is $start->{type},   'http.response.start', 'right type';
    is $start->{status}, 404,                   'right status';
    like $body->{body}, qr/Page Not Found/, 'right content';
    ticks();
    ok $server->{done}, 'promise has been resolved';
  };

  subtest 'Disconnect before the handshake' => sub {
    $finished = 0;
    my $server = connect_app(scope(type => 'websocket', path => '/late', headers => [@handshake]));
    $server->{event}->({type => 'websocket.disconnect', code => 1006});
    ticks();
    is_deeply $server->{sent}, [], 'nothing has been sent';
    ok $server->{done}, 'promise has been resolved';
  };
};

done_testing();
