use Mojo::Base -strict;

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

use Test::More;
use Test::Mojo;

use Mojo::Server::Daemon;
use Mojo::URL;
use Mojolicious;
use Mojolicious::Lite;

# Test server with various response variants
my $app    = Mojolicious->new;
my $daemon = Mojo::Server::Daemon->new(listen => ['http://127.0.0.1'], silent => 1, app => $app);
my $port   = $daemon->start->ports->[0];
my $url    = Mojo::URL->new("http://127.0.0.1:$port");
my $r      = $app->routes;
$r->get(
  '/size/:code/:length' => {code => 204, length => 0} => sub {
    my $c      = shift;
    my $code   = $c->param('code');
    my $length = $c->param('length');
    $c->res->headers->header('X-Mojo-App' => 'Size');
    $c->render(data => 'x' x $length, status => $code);
  }
)->name('size');
$r->get(
  '/redirect/:code1/:code2/:length' => {code1 => 302, code2 => 204, length => 0} => sub {
    my $c      = shift;
    my $code1  = $c->param('code1');
    my $code2  = $c->param('code2');
    my $length = $c->param('length');
    $c->res->headers->header('X-Mojo-App' => 'Redirect');
    $c->res->code($code1);
    $c->redirect_to($c->url_for('size', {code => $code2, length => $length})->to_abs);
  }
)->name('redirect');
$r->get(
  '/res1' => sub {
    my $c = shift;
    $c->res->headers->header('X-Mojo-App' => 'One');
    $c->render(data => 'One!');
  }
);
$r->get(
  '/res2' => sub {
    my $c = shift;
    $c->res->headers->header('X-Mojo-App' => 'Two');
    $c->write('Tw');
    $c->write('o!');
    $c->write('');
  }
);
$r->any(
  '/res3' => sub {
    my $c = shift;
    $c->res->headers->header('X-Mojo-App'    => 'Three');
    $c->res->headers->header('X-Mojo-Method' => $c->req->method);
    $c->res->headers->header('X-Mojo-More'   => $c->req->headers->header('X-Mojo-More') // '');
    $c->res->headers->header('X-Mojo-Body'   => length $c->req->body);
    $c->write_chunk('Th');
    $c->write_chunk('ree!');
    $c->write_chunk('');
  }
);
$r->get(
  '/res4' => sub {
    my $c = shift;
    $c->res->headers->header('X-Mojo-App' => 'Four');
    $c->render(data => '', status => 204);
  }
);
$r->get(
  '/res5' => sub {
    my $c = shift;
    Mojo::IOLoop->stream($c->tx->connection)->close;
  }
);
$r->get(
  '/res6' => sub {
    my $c = shift;
    $c->res->headers->content_length(4);
    $c->write;
    Mojo::IOLoop->timer(0.1 => sub { $c->write("Six!") });
  }
);
$r->get(
  '/cookie' => sub {
    my $c      = shift;
    my $before = $c->cookie('test') // 'none';
    $c->cookie(test => 'works')->render(text => $before);
  }
);

# Test server with unusual responses
my $raw;
my $raw_id = Mojo::IOLoop->server(
  {address => '127.0.0.1'} => sub {
    my ($loop, $stream) = @_;
    $stream->on(read => sub { shift->write($raw) });
  }
);
my $raw_port = Mojo::IOLoop->acceptor($raw_id)->port;

# Test server with full control over the connection
my $backend;
my $backend_id   = Mojo::IOLoop->server({address => '127.0.0.1'} => sub { $backend->($_[1]) });
my $backend_port = Mojo::IOLoop->acceptor($backend_id)->port;

my ($client_stream, $before);
get '/backend' => sub {
  my $c = shift;
  $client_stream = Mojo::IOLoop->stream($c->tx->connection);
  $before->($c) if $before;
  $c->proxy->get_p("http://127.0.0.1:$backend_port");
};

my $raw_headers;
get '/raw' => sub {
  my $c = shift;
  $c->tx->on(finish => sub { $raw_headers = shift->res->headers->to_hash });
  $c->proxy->get_p("http://127.0.0.1:$raw_port");
};

get '/proxy1/*target' => sub {
  my $c      = shift;
  my $target = $c->stash('target');
  $c->proxy->get_p($url->clone->path($target))->catch(sub {
    my $err = shift;
    $c->render(text => "Error: $err", status => 400);
  });
};

patch '/proxy2/*target' => sub {
  my $c      = shift;
  my $target = $c->stash('target');
  $c->proxy->post_p($url->path($target), {'X-Mojo-More' => 'Less'}, 'Hello!');
};

get '/proxy3/:method/*target' => sub {
  my $c = shift;

  my $method = $c->stash('method');
  my $target = $c->stash('target');

  my $tx = $c->ua->build_tx($method, $url->path($target));
  $c->proxy->start_p($tx);

  $tx->res->content->once(
    body => sub {
      $c->res->headers->remove('X-Mojo-App');
      $c->res->headers->header('X-Mojo-Proxy1' => 'just');
      $c->res->headers->header('X-Mojo-Proxy2' => 'works!');
    }
  );
};

my $t = Test::Mojo->new;

subtest 'Various response variants' => sub {
  $t->get_ok('/proxy1/size/200/2')
    ->status_is(200)
    ->header_is('X-Mojo-App'     => 'Size')
    ->header_is('Content-Length' => 2)
    ->content_is('xx');
  $t->get_ok('/proxy1/size/200/1')
    ->status_is(200)
    ->header_is('X-Mojo-App'     => 'Size')
    ->header_is('Content-Length' => 1)
    ->content_is('x');
  $t->get_ok('/proxy1/size/200/0')
    ->status_is(200)
    ->header_is('X-Mojo-App'     => 'Size')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/size/204/0')
    ->status_is(204)
    ->header_is('X-Mojo-App'     => 'Size')
    ->header_is('Content-Length' => undef)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/304/200/1')
    ->status_is(304)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => undef)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/302/200/1')
    ->status_is(302)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/301/200/1')
    ->status_is(301)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/304/200/0')
    ->status_is(304)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => undef)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/302/200/0')
    ->status_is(302)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/301/200/0')
    ->status_is(301)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/304/204/0')
    ->status_is(304)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => undef)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/302/204/0')
    ->status_is(302)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/redirect/301/204/0')
    ->status_is(301)
    ->header_is('X-Mojo-App'     => 'Redirect')
    ->header_is('Content-Length' => 0)
    ->content_is('');
  $t->get_ok('/proxy1/res1')->status_is(200)->header_is('X-Mojo-App' => 'One')->content_is('One!');
  $t->get_ok('/proxy1/res2')->status_is(200)->header_is('X-Mojo-App' => 'Two')->content_is('Two!');
  $t->get_ok('/proxy1/res3')
    ->status_is(200)
    ->header_is('X-Mojo-App'    => 'Three')
    ->header_is('X-Mojo-Method' => 'GET')
    ->header_is('X-Mojo-More'   => '')
    ->header_is('X-Mojo-Body'   => 0)
    ->content_is('Three!');
  $t->get_ok('/proxy1/res4')->status_is(204)->header_is('X-Mojo-App' => 'Four')->content_is('');
  $t->get_ok('/proxy1/res5')->status_is(400)->content_like(qr/Error: /);
  $t->get_ok('/proxy1/res6')->status_is(200)->content_is('Six!');
};

subtest 'Custom request' => sub {
  $t->patch_ok('/proxy2/res3')
    ->status_is(200)
    ->header_is('X-Mojo-App'    => 'Three')
    ->header_is('X-Mojo-Method' => 'POST')
    ->header_is('X-Mojo-More'   => 'Less')
    ->header_is('X-Mojo-Body'   => 6)
    ->content_is('Three!');
};

subtest 'Response modification' => sub {
  $t->get_ok('/proxy3/GET/res1')
    ->status_is(200)
    ->header_exists_not('X-Mojo-App')
    ->header_is('X-Mojo-Proxy1' => 'just')
    ->header_is('X-Mojo-Proxy2' => 'works!')
    ->content_is('One!');
  $t->get_ok('/proxy3/POST/res3')
    ->status_is(200)
    ->header_is('X-Mojo-Method' => 'POST')
    ->header_exists_not('X-Mojo-App')
    ->header_is('X-Mojo-Proxy1' => 'just')
    ->header_is('X-Mojo-Proxy2' => 'works!')
    ->content_is('Three!');
};

subtest 'Cookies are not shared' => sub {
  $t->reset_session;
  $t->get_ok('/proxy1/cookie')->status_is(200)->header_like('Set-Cookie' => qr/test=works/)->content_is('none');
  is_deeply $t->app->ua->cookie_jar->all, [], 'no cookies';
  $t->get_ok('/proxy1/cookie')->status_is(200)->content_is('none');
};

subtest 'Unexpected 1xx response' => sub {
  $raw = "HTTP/1.1 103 Early Hints\x0d\x0aLink: </foo>\x0d\x0a\x0d\x0a"
    . "HTTP/1.1 200 OK\x0d\x0aContent-Length: 5\x0d\x0a\x0d\x0aHello";
  $t->get_ok('/raw')->status_is(200)->header_exists_not('Link')->content_is('Hello');
};

subtest 'Chunked response with "Content-Length" header' => sub {
  $raw = "HTTP/1.1 200 OK\x0d\x0aContent-Length: 3\x0d\x0aTransfer-Encoding: chunked\x0d\x0a\x0d\x0a"
    . "5\x0d\x0aHello\x0d\x0a0\x0d\x0a\x0d\x0a";
  $t->get_ok('/raw')->status_is(200)->content_is('Hello');
  is $raw_headers->{'Transfer-Encoding'}, 'chunked', 'right "Transfer-Encoding" value';
  is $raw_headers->{'Content-Length'},    undef,     'no "Content-Length" value';
};

subtest 'Connection problems' => sub {
  my $request = sub {
    my ($method, $cb) = @_;
    my $promise = Mojo::Promise->new;
    my $buffer  = '';
    Mojo::IOLoop->client(
      {port => $t->ua->server->nb_url->port} => sub {
        my ($loop, $err, $stream) = @_;
        $stream->on(read  => sub { $buffer .= pop and $cb && $cb->($stream) });
        $stream->on(close => sub { $promise->resolve($buffer) });
        $stream->write("$method /backend HTTP/1.1\x0d\x0a\x0d\x0a");
      }
    );
    return $promise->timeout(5 => 'Timeout');
  };

  # Very large response
  my $large = sub {
    my ($closed, $start) = @_;
    return sub {
      my $stream = shift;
      $stream->on(close => sub { $closed->resolve(shift->bytes_written) });
      $stream->on(
        read => sub {
          my $stream = shift;
          $start->() if $start;
          my $cb;
          $cb = sub { shift->write('a' x 100000 => $cb) };
          $stream->write("HTTP/1.1 200 OK\x0d\x0aContent-Length: 100000000\x0d\x0a\x0d\x0a" => $cb);
        }
      );
    };
  };
  my $wait = sub {
    my ($result, $err);
    shift->then(sub { $result = shift }, sub { $err = shift })->wait;
    return $result // $err;
  };

  subtest 'HEAD request' => sub {
    my $closed = Mojo::Promise->new;
    $backend = $large->($closed);
    $t->head_ok('/backend')->status_is(200)->header_is('Content-Length' => 100000000)->content_is('');
    cmp_ok $wait->($closed->timeout(5 => 1e9)), '<', 50000000, 'backend connection has been closed early';
    $t->get_ok('/proxy1/res1')->status_is(200)->content_is('One!');
    ok $t->tx->kept_alive, 'client connection has been kept alive';
  };

  subtest 'Client disconnects before the response' => sub {
    my $closed = Mojo::Promise->new;
    $backend = $large->($closed, sub { $client_stream->close });
    $request->('GET');
    cmp_ok $wait->($closed->timeout(5 => 1e9)), '<', 50000000, 'backend connection has been closed early';
  };

  subtest 'Client disconnects during the response' => sub {
    my $closed = Mojo::Promise->new;
    $backend = $large->($closed);
    $request->('GET', sub { shift->close });
    cmp_ok $wait->($closed->timeout(5 => 1e9)), '<', 50000000, 'backend connection has been closed early';
  };

  subtest 'Slow client' => sub {
    my ($first, $finished) = (undef, Mojo::Promise->new);
    $backend = sub {
      my $stream = shift;
      $stream->on(
        read => sub {
          return $stream->write("HTTP/1.1 200 OK\x0d\x0aConnection: close\x0d\x0aContent-Length: 2\x0d\x0a\x0d\x0aOk")
            if $first;
          $first = $stream;
          $stream->write("HTTP/1.1 200 OK\x0d\x0aContent-Length: 5000001\x0d\x0a\x0d\x0a" . 'a' x 5000000);
        }
      );
    };

    # Backpressure rises with the last byte of the response
    $before = sub {
      my $c = shift;
      $client_stream->high_water_mark(10000000);
      my $id;
      $id = Mojo::IOLoop->recurring(
        0.05 => sub {
          return unless $client_stream->bytes_waiting > 1000000;
          Mojo::IOLoop->remove($id);
          $client_stream->high_water_mark(1);
          Mojo::IOLoop->timer(0.25 => sub { $first->write('a') });
          Mojo::IOLoop->timer(0.5  => sub { $finished->resolve });
        }
      );
    };
    my $client;
    $request->('GET', sub { ($client = shift)->stop });
    $wait->($finished->timeout(5));
    undef $before;
    my $ua = $t->app->ua;
    is $wait->($ua->get_p("http://127.0.0.1:$backend_port")->then(sub { shift->res->body })->timeout(2 => 'Timeout')),
      'Ok', 'backend connection is usable';
    $_->close for $client, $first;
  };

  subtest 'Backend disconnects during the response' => sub {
    my $response;
    $backend = sub {
      shift->on(
        read => sub {
          shift->write($response => sub { shift->close });
        }
      );
    };
    $response = "HTTP/1.1 200 OK\x0d\x0aContent-Length: 10\x0d\x0a\x0d\x0aHello";
    like $wait->($request->('GET')), qr/\x0d\x0a\x0d\x0aHello$/, 'connection closed after incomplete response';
    $response = "HTTP/1.1 200 OK\x0d\x0aTransfer-Encoding: chunked\x0d\x0a\x0d\x0a5\x0d\x0aHello\x0d\x0a";
    like $wait->($request->('GET')), qr/\x0d\x0a\x0d\x0a5\x0d\x0aHello$/, 'connection closed without last chunk';
  };
};

done_testing();
