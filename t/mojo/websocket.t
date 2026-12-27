use Mojo::Base -strict;

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

use Test::More;
use Mojo::ByteStream qw(b);
use Mojo::IOLoop;
use Mojo::Promise;
use Mojo::Transaction::WebSocket;
use Mojo::UserAgent;
use Mojo::WebSocket qw(build_frame server_handshake);
use Mojolicious::Lite;
use Socket qw(SO_RCVBUF SO_SNDBUF SOL_SOCKET);

# Max WebSocket size
{
  local $ENV{MOJO_MAX_WEBSOCKET_SIZE} = 1024;
  is(Mojo::Transaction::WebSocket->new->max_websocket_size, 1024, 'right value');
}

# Silence
app->log->level('trace')->unsubscribe('message');

# Avoid exception template
app->renderer->paths->[0] = app->home->child('public');

get '/link' => sub {
  my $c = shift;
  $c->render(text => $c->url_for('index')->to_abs);
};

websocket '/' => sub {
  my $c = shift;
  $c->on(finish => sub { shift->stash->{finished}++ });
  $c->on(
    message => sub {
      my ($c, $msg) = @_;
      my $url = $c->url_for->to_abs;
      $c->send("${msg}test2$url");
    }
  );
} => 'index';

get '/something/else' => sub {
  my $c       = shift;
  my $timeout = Mojo::IOLoop->singleton->stream($c->tx->connection)->timeout;
  $c->render(text => "${timeout}failed!");
};

websocket '/early_start' => sub {
  my $c = shift;
  $c->send('test' . ($c->tx->established ? 1 : 0));
  $c->on(
    message => sub {
      my ($c, $msg) = @_;
      $c->send("${msg}test" . ($c->tx->established ? 1 : 0));
      $c->finish(1000 => 'I ♥ Mojolicious!');
    }
  );
};

websocket '/early_finish' => sub {
  my $c = shift;
  Mojo::IOLoop->next_tick(sub { $c->rendered(101)->finish(4000, 'kaboom') });
};

websocket '/denied' => sub {
  my $c = shift;
  $c->tx->handshake->on(finish => sub { $c->stash->{handshake}++ });
  $c->on(finish => sub { shift->stash->{finished}++ });
  $c->render(text => 'denied', status => 403);
};

websocket '/subreq' => sub {
  my $c = shift;
  $c->ua->websocket(
    '/echo' => sub {
      my ($ua, $tx) = @_;
      $tx->on(
        message => sub {
          my ($tx, $msg) = @_;
          $c->send($msg);
          $tx->finish;
          $c->finish;
        }
      );
      $tx->send('test1');
    }
  );
  $c->send('test0');
  $c->on(finish => sub { shift->stash->{finished}++ });
};

websocket '/echo' => sub {
  shift->on(message => sub { shift->send(shift) });
};

websocket '/double_echo' => sub {
  shift->on(
    message => sub {
      my ($c, $msg) = @_;
      $c->send($msg => sub { shift->send($msg) });
    }
  );
};

my (@large, $large_finished);
websocket '/large' => sub {
  my $c = shift;
  $c->tx->with_compression;
  $c->on(message => sub { push @large, substr pop, 0, 3 });
  $c->on(finish  => sub { $large_finished++ });
};

get '/large_progress' => sub { shift->render(text => scalar @large) };

websocket '/large_send' => sub {
  my $c = shift;
  $c->tx->with_compression;
  $c->on(message => sub { my $c = shift; $c->send($_ . 'a' x 200000) for 100 .. 299; $c->finish });
};

my @large_promises;
websocket '/large_promises' => sub {
  my $ws   = shift->accept(compression => 1);
  my $next = sub {
    my $next = __SUB__;
    $ws->receive_p->then(sub {
      return $large_finished++ && undef unless defined(my $msg = shift);
      push @large_promises, substr $msg, 0, 3;
      return $next->();
    });
  };
  $next->();
};

get '/large_promises_progress' => sub { shift->render(text => scalar @large_promises) };

websocket '/greetings' => sub {
  my $ws = shift->accept;
  $ws->send($_) for 1 .. 3;
};

my $successive;
websocket '/successive' => sub {
  shift->on(
    message => sub {
      my ($c, $msg) = @_;
      $c->send($msg) for 1 .. 3;
      $successive = @{Mojo::IOLoop->stream($c->tx->connection)->subscribers('drain')};
    }
  );
};

websocket '/trim' => sub {
  shift->on(message => sub { shift->send(b(shift)->trim) });
};

websocket '/dead' => sub { die 'i see dead processes' };

websocket '/foo' => sub { shift->rendered->res->code('403')->message("i'm a teapot") };

websocket '/close' => sub {
  shift->on(message => sub { Mojo::IOLoop->remove(shift->tx->connection) });
};

websocket '/timeout' => sub {
  shift->inactivity_timeout(0.25)->on(finish => sub { shift->stash->{finished}++ });
};

my ($flood_frames, $flood_waiting) = (0, 0);
websocket '/flood' => sub {
  my $c      = shift;
  my $stream = Mojo::IOLoop->stream($c->tx->connection)->high_water_mark(16384);
  $stream->handle->setsockopt(SOL_SOCKET, SO_SNDBUF, 4096);
  $c->on(
    frame => sub {
      $flood_frames++;
      $flood_waiting = $stream->bytes_waiting if $stream->bytes_waiting > $flood_waiting;
    }
  );
};

my $ua = app->ua;

subtest 'URL for WebSocket' => sub {
  my $res = $ua->get('/link')->result;
  is $res->code, 200, 'right status';
  like $res->body, qr!ws://127\.0\.0\.1:\d+/!, 'right content';
};

subtest 'Plain HTTP request' => sub {
  my $res = $ua->get('/early_start')->res;
  is $res->code, 404, 'right status';
  like $res->body, qr/Page Not Found/, 'right content';
};

subtest 'Plain WebSocket' => sub {
  my ($stash, $result);
  app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $ua->websocket(
    '/' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish  => sub { Mojo::IOLoop->stop });
      $tx->on(message => sub { shift->finish; $result = shift });
      $tx->send('test1');
    }
  );
  Mojo::IOLoop->start;
  Mojo::IOLoop->one_tick until $stash->{finished};
  is $stash->{finished}, 1, 'finish event has been emitted once';
  like $result, qr!test1test2ws://127\.0\.0\.1:\d+/!, 'right result';
};

subtest 'Failed WebSocket connection' => sub {
  my ($code, $body, $ws);
  $ua->websocket(
    '/something/else' => sub {
      my ($ua, $tx) = @_;
      $ws   = $tx->is_websocket;
      $code = $tx->res->code;
      $body = $tx->res->body;
      Mojo::IOLoop->stop;
    }
  );
  Mojo::IOLoop->start;
  ok !$ws, 'not a WebSocket';
  is $code, 200, 'right status';
  ok $body =~ /^(\d+)failed!$/ && $1 == 30, 'right content';
};

subtest 'Server directly sends a message' => sub {
  my ($established, $status, $msg, $result);
  $ua->websocket(
    '/early_start' => sub {
      my ($ua, $tx) = @_;
      $established = $tx->established;
      $tx->on(
        finish => sub {
          my ($tx, $code, $reason) = @_;
          ($status, $msg) = ($code, $reason);
          Mojo::IOLoop->stop;
        }
      );
      $tx->on(
        message => sub {
          my ($tx, $msg) = @_;
          $result .= $msg;
          $tx->send('test2');
        }
      );
    }
  );
  Mojo::IOLoop->start;
  ok $established, 'connection established';
  is $status, 1000,               'right status';
  is $msg,    'I ♥ Mojolicious!', 'right message';
  is $result, 'test0test2test1',  'right result';
};

subtest 'WebSocket connection gets closed very fast' => sub {
  my $status;
  $ua->websocket(
    '/early_finish' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish => sub { $status = [@_[1, 2]]; Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  is $status->[0], 4000,     'right status';
  is $status->[1], 'kaboom', 'right message';
};

subtest 'Connection denied' => sub {
  my ($stash, $code, $ws);
  app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $ua->websocket(
    '/denied' => sub {
      my ($ua, $tx) = @_;
      $ws   = $tx->is_websocket;
      $code = $tx->res->code;
      Mojo::IOLoop->stop;
    }
  );
  Mojo::IOLoop->start;
  Mojo::IOLoop->one_tick until $stash->{finished};
  is $stash->{handshake}, 1, 'finish event has been emitted once for handshake';
  is $stash->{finished},  1, 'finish event has been emitted once';
  ok !$ws, 'not a WebSocket';
  is $code, 403, 'right status';
};

subtest 'Subrequests' => sub {
  my ($stash, $code, $result);
  app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $ua->websocket(
    '/subreq' => sub {
      my ($ua, $tx) = @_;
      $code = $tx->res->code;
      $tx->on(message => sub { $result .= pop });
      $tx->on(finish  => sub { Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  Mojo::IOLoop->one_tick until $stash->{finished};
  is $stash->{finished}, 1,            'finish event has been emitted once';
  is $code,              101,          'right status';
  is $result,            'test0test1', 'right result';
};

subtest 'Concurrent subrequests' => sub {
  my ($code,  $result);
  my ($code2, $result2);
  my $promise = Mojo::Promise->new;
  $ua->websocket(
    '/subreq' => sub {
      my ($ua, $tx) = @_;
      $code = $tx->res->code;
      $tx->on(
        message => sub {
          my ($tx, $msg) = @_;
          $result .= $msg;
          $tx->finish if $msg eq 'test1';
        }
      );
      $tx->on(finish => sub { $promise->resolve });
    }
  );
  my $promise2 = Mojo::Promise->new;
  $ua->websocket(
    '/subreq' => sub {
      my ($ua, $tx) = @_;
      $code2 = $tx->res->code;
      $tx->on(message => sub { $result2 .= pop });
      $tx->on(finish  => sub { $promise2->resolve });
    }
  );
  Mojo::Promise->all($promise, $promise2)->wait;
  is $code,    101,          'right status';
  is $result,  'test0test1', 'right result';
  is $code2,   101,          'right status';
  is $result2, 'test0test1', 'right result';
};

subtest 'Client-side drain callback' => sub {
  my $result;
  my ($drain, $counter);
  $ua->websocket(
    '/echo' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish => sub { Mojo::IOLoop->stop });
      $tx->on(
        message => sub {
          my ($tx, $msg) = @_;
          $result .= $msg;
          $tx->finish if ++$counter == 2;
        }
      );
      $tx->send(
        'hi!' => sub {
          shift->send('there!');
          $drain += @{Mojo::IOLoop->stream($tx->connection)->subscribers('drain')};
        }
      );
    }
  );
  Mojo::IOLoop->start;
  is $result, 'hi!there!', 'right result';
  is $drain,  0,           'no leaking subscribers';
};

subtest 'Server-side drain callback' => sub {
  my $result;
  my $counter = 0;
  $ua->websocket(
    '/double_echo' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish => sub { Mojo::IOLoop->stop });
      $tx->on(
        message => sub {
          my ($tx, $msg) = @_;
          $result .= $msg;
          $tx->finish if ++$counter == 2;
        }
      );
      $tx->send('hi!');
    }
  );
  Mojo::IOLoop->start;
  is $result, 'hi!hi!', 'right result';
};

subtest 'Successive messages share one drain callback' => sub {
  my ($result, $drain) = ('');
  $ua->websocket(
    '/successive' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish => sub { Mojo::IOLoop->stop });
      $tx->on(
        message => sub {
          my ($tx, $msg) = @_;
          $result .= $msg;
          $tx->finish if length $result == 9;
        }
      );
      $tx->send($_) for 1 .. 3;
      $drain = @{Mojo::IOLoop->stream($tx->connection)->subscribers('drain')};
    }
  );
  Mojo::IOLoop->start;
  is $result,     '111222333', 'right result';
  is $drain,      1,           'one client-side callback';
  is $successive, 1,           'one server-side callback';
};

subtest 'Sending objects' => sub {
  my $result;
  $ua->websocket(
    '/trim' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish  => sub { Mojo::IOLoop->stop });
      $tx->on(message => sub { shift->finish; $result = shift });
      $tx->send(b(' foo bar '));
    }
  );
  Mojo::IOLoop->start;
  is $result, 'foo bar', 'right result';
};

subtest 'Promises' => sub {
  my $result;
  $ua->websocket_p('/trim')->then(sub {
    my $tx      = shift;
    my $promise = Mojo::Promise->new;
    $tx->on(finish  => sub { $promise->resolve });
    $tx->on(message => sub { shift->finish; $result = pop });
    $tx->send(' also works! ');
    return $promise;
  })->wait;
  is $result, 'also works!', 'right result';
  $result = undef;
  $ua->websocket_p('/foo')->then(sub { $result = 'test failed' })->catch(sub { $result = shift })->wait;
  is $result, 'WebSocket handshake failed', 'right result';
  $result = undef;
  $ua->websocket_p($ua->server->url->to_abs->scheme('wsss'))
    ->then(sub { $result  = 'test failed' })
    ->catch(sub { $result = shift })
    ->wait;
  is $result, 'Unsupported protocol: wsss', 'right result';
};

subtest 'Dies' => sub {
  my ($ws, $code, $msg);
  my $finished;
  $ua->websocket(
    '/dead' => sub {
      my ($ua, $tx) = @_;
      $finished = $tx->is_finished;
      $ws       = $tx->is_websocket;
      $code     = $tx->res->code;
      $msg      = $tx->res->message;
      Mojo::IOLoop->stop;
    }
  );
  Mojo::IOLoop->start;
  ok $finished, 'transaction is finished';
  ok !$ws,      'not a websocket';
  is $code, 500,                     'right status';
  is $msg,  'Internal Server Error', 'right message';
};

subtest 'Forbidden' => sub {
  my ($ws, $code, $msg);
  $ua->websocket(
    '/foo' => sub {
      my ($ua, $tx) = @_;
      $ws   = $tx->is_websocket;
      $code = $tx->res->code;
      $msg  = $tx->res->message;
      Mojo::IOLoop->stop;
    }
  );
  Mojo::IOLoop->start;
  ok !$ws, 'not a websocket';
  is $code, 403,            'right status';
  is $msg,  "i'm a teapot", 'right message';
};

subtest 'Connection close' => sub {
  my $status;
  $ua->websocket(
    '/close' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish => sub { (undef, $status, undef) = @_; Mojo::IOLoop->stop });
      $tx->send('test1');
    }
  );
  Mojo::IOLoop->start;
  is $status, 1006, 'right status';
};

subtest 'Unsupported protocol' => sub {
  my $error;
  $ua->websocket(
    'wsss://example.com' => sub {
      my ($ua, $tx) = @_;
      $error = $tx->error;
      Mojo::IOLoop->stop;
    }
  );
  Mojo::IOLoop->start;
  is $error->{message}, 'Unsupported protocol: wsss', 'right error';
};

subtest '16-bit length' => sub {
  my $result;
  $ua->websocket(
    '/echo' => sub {
      my ($ua, $tx) = @_;
      $tx->on(finish  => sub { Mojo::IOLoop->stop });
      $tx->on(message => sub { shift->finish; $result = shift });
      $tx->send('hi!' x 100);
    }
  );
  Mojo::IOLoop->start;
  is $result, 'hi!' x 100, 'right result';
};

subtest 'Timeout' => sub {
  my $logs = app->log->capture('trace');
  my $stash;
  app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $ua->websocket(
    '/timeout' => sub {
      pop->on(finish => sub { Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  Mojo::IOLoop->one_tick until $stash->{finished};
  is $stash->{finished}, 1, 'finish event has been emitted once';
  like $logs, qr/Inactivity timeout/, 'right log message';
  undef $logs;
};

subtest 'Frame sent together with handshake' => sub {
  my $stash;
  app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  my $buffer = '';
  Mojo::IOLoop->client(
    {port => $ua->server->nb_url->port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(
        read => sub {
          my ($stream, $chunk) = @_;
          $buffer .= $chunk;
          $stream->close if $buffer =~ /test1test2ws:/;
        }
      );
      $stream->write("GET / HTTP/1.1\x0d\x0a"
          . "Connection: Upgrade\x0d\x0a"
          . "Upgrade: websocket\x0d\x0a"
          . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\x0d\x0a"
          . "Sec-WebSocket-Version: 13\x0d\x0a\x0d\x0a"
          . build_frame(1, 1, 0, 0, 0, 1, 'test1'));
    }
  );
  Mojo::IOLoop->one_tick until $stash->{finished};
  like $buffer, qr/101 Switching Protocols.*test1test2ws:/s, 'right response';
  is $stash->{finished}, 1, 'finish event has been emitted once';
};

subtest 'Promises' => sub {
  subtest 'Receive messages' => sub {
    my (@messages, $code);
    $ua->websocket_p('/large_send' => {'Sec-WebSocket-Extensions' => 'permessage-deflate'})->then(sub {
      my $tx = shift;
      $tx->on(finish => sub { $code = $_[1] });
      my $next = sub {
        my $next = __SUB__;
        $tx->receive_p->then(sub {
          return unless defined(my $msg = shift);
          push @messages, substr $msg, 0, 3;
          return $next->();
        });
      };
      return $tx->send_p('start')->then($next);
    })->wait;
    is_deeply \@messages, [100 .. 299], 'all messages in the right order';
    is $code, 1005, 'right status';
  };

  subtest 'Finish with messages that have not been received' => sub {
    my ($msg, $code, $error);
    my $timeout = $ua->inactivity_timeout;
    $ua->inactivity_timeout(5);
    $ua->websocket_p('/greetings')->then(sub {
      my $tx      = shift;
      my $promise = Mojo::Promise->new;
      $tx->on(finish => sub { ($code, $error) = ($_[1], $tx->error); $promise->resolve });
      $tx->receive_p->then(sub { $msg = shift; Mojo::Promise->timer(0.1) })->then(sub { $tx->finish(1000) });
      return $promise;
    })->wait;
    $ua->inactivity_timeout($timeout);
    is $msg,   1,     'right message';
    is $code,  1000,  'right status';
    is $error, undef, 'no error';
  };

  subtest 'Subscriber added after messages have arrived' => sub {
    my @msgs;
    my $timeout = $ua->inactivity_timeout;
    $ua->inactivity_timeout(5);
    $ua->websocket_p('/greetings')->then(sub {
      my $tx      = shift;
      my $promise = Mojo::Promise->new;
      $tx->on(finish => sub { $promise->resolve });
      $tx->receive_p->then(sub {
        push @msgs, shift;
        $tx->on(message => sub { push(@msgs, $_[1]) == 3 and $tx->finish });
      });
      return $promise;
    })->wait;
    $ua->inactivity_timeout($timeout);
    is_deeply \@msgs, [1, 2, 3], 'right messages';
  };

  subtest 'Messages waiting to be received' => sub {
    my $ws = Mojo::Transaction::WebSocket->new->accept;
    ok !$ws->has_message, 'no message';
    $ws->server_read(build_frame(0, 1, 0, 0, 0, 1, 'one') . build_frame(0, 1, 0, 0, 0, 1, 'two'));
    ok $ws->has_message, 'first message';
    $ws->receive_p;
    ok $ws->has_message, 'second message';
    $ws->receive_p;
    ok !$ws->has_message, 'no more messages';
  };

  subtest 'Messages sent together with handshake' => sub {
    my $id = Mojo::IOLoop->server(
      {address => '127.0.0.1'} => sub {
        my ($loop, $stream) = @_;
        my $buffer = '';
        $stream->on(
          read => sub {
            my ($stream, $chunk) = @_;
            return unless ($buffer .= $chunk) =~ /\x0d\x0a\x0d\x0a$/;
            my $ws = Mojo::Transaction::WebSocket->new;
            $ws->handshake(Mojo::Transaction::HTTP->new)->req->parse($buffer);
            server_handshake $ws;
            $stream->write("HTTP/1.1 101 Switching Protocols\x0d\x0a"
                . "Connection: Upgrade\x0d\x0a"
                . "Upgrade: websocket\x0d\x0a"
                . "Sec-WebSocket-Accept: @{[$ws->res->headers->sec_websocket_accept]}\x0d\x0a\x0d\x0a"
                . build_frame(0, 1, 0, 0, 0, 1, 'one')
                . build_frame(0, 1, 0, 0, 0, 1, 'two'));
          }
        );
      }
    );
    my $url = 'ws://127.0.0.1:' . Mojo::IOLoop->acceptor($id)->port;

    my @messages;
    $ua->websocket_p($url)->then(sub {
      my $tx      = shift;
      my $promise = Mojo::Promise->new;
      $tx->on(message => sub { push @messages, pop; $promise->resolve if @messages == 2 });
      return Mojo::Promise->race($promise, Mojo::Promise->timer(5))->then(sub { $tx->finish });
    })->wait;
    is_deeply \@messages, ['one', 'two'], 'right messages with events';

    @messages = ();
    $ua->websocket_p($url)->then(sub {
      my $tx = shift;
      return $tx->receive_p->then(sub { push @messages, shift; $tx->receive_p })
        ->then(sub { push @messages, shift; $tx->finish });
    })->wait;
    is_deeply \@messages, ['one', 'two'], 'right messages with promises';
    Mojo::IOLoop->remove($id);
  };
};

subtest 'Many large compressed messages at once' => sub {
  my $extensions = {'Sec-WebSocket-Extensions' => 'permessage-deflate'};

  subtest 'Server' => sub {
    my $ws     = Mojo::Transaction::WebSocket->new({compressed => 1});
    my $frames = join '', map { build_frame 1, @{$ws->build_message({text => $_ . 'a' x 200000})} } 100 .. 499;
    my $progress;
    Mojo::IOLoop->client(
      {port => $ua->server->nb_url->port} => sub {
        my ($loop, $err, $stream) = @_;
        $stream->on(
          read => sub {
            my $stream = shift;
            $stream->write($frames => sub { shift->close });
            $ua->get('/large_progress' => sub { $progress = pop->res->body });
          }
        );
        $stream->write("GET /large HTTP/1.1\x0d\x0a"
            . "Connection: Upgrade\x0d\x0a"
            . "Upgrade: websocket\x0d\x0a"
            . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\x0d\x0a"
            . "Sec-WebSocket-Extensions: permessage-deflate\x0d\x0a"
            . "Sec-WebSocket-Version: 13\x0d\x0a\x0d\x0a");
      }
    );
    Mojo::IOLoop->one_tick until $large_finished && defined $progress;
    is_deeply \@large, [100 .. 499], 'all messages in the right order';
    ok $progress < 400, 'other requests are handled between messages';
    is $large_finished, 1, 'finish event has been emitted once';
  };

  subtest 'Server with promises' => sub {
    my $ws     = Mojo::Transaction::WebSocket->new({compressed => 1});
    my $frames = join '', map { build_frame 1, @{$ws->build_message({text => $_ . 'a' x 200000})} } 100 .. 499;
    my $progress;
    $large_finished = 0;
    Mojo::IOLoop->client(
      {port => $ua->server->nb_url->port} => sub {
        my ($loop, $err, $stream) = @_;
        $stream->on(
          read => sub {
            my $stream = shift;
            $stream->write($frames => sub { shift->close });
            $ua->get('/large_promises_progress' => sub { $progress = pop->res->body });
          }
        );
        $stream->write("GET /large_promises HTTP/1.1\x0d\x0a"
            . "Connection: Upgrade\x0d\x0a"
            . "Upgrade: websocket\x0d\x0a"
            . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\x0d\x0a"
            . "Sec-WebSocket-Extensions: permessage-deflate\x0d\x0a"
            . "Sec-WebSocket-Version: 13\x0d\x0a\x0d\x0a");
      }
    );
    Mojo::IOLoop->one_tick until $large_finished && defined $progress;
    is_deeply \@large_promises, [100 .. 499], 'all messages in the right order';
    ok $progress < 400, 'other requests are handled between messages';
    is $large_finished, 1, 'loop has ended once';
  };

  subtest 'User agent' => sub {
    my (@messages, $progress, $code);
    $ua->websocket(
      '/large_send' => $extensions => sub {
        my ($ua, $tx) = @_;
        $tx->on(
          message => sub {
            my ($tx, $msg) = @_;
            push @messages, substr $msg, 0, 3;
            Mojo::IOLoop->timer(0 => sub { $progress //= @messages });
          }
        );
        $tx->on(finish => sub { $code = $_[1]; Mojo::IOLoop->stop });
        $tx->send('start');
      }
    );
    Mojo::IOLoop->start;
    is_deeply \@messages, [100 .. 299], 'all messages in the right order';
    ok $progress < 10, 'event loop is not blocked';
    is $code, 1005, 'right status';
  };

  subtest 'Connection closed between messages' => sub {
    my ($num, $finished) = (0, 0);
    $ua->websocket(
      '/large_send' => $extensions => sub {
        my ($ua, $tx) = @_;
        $tx->on(message => sub { Mojo::IOLoop->remove(shift->connection) if ++$num == 3 });
        $tx->on(finish  => sub { $finished++ });
        $tx->send('start');
      }
    );
    Mojo::IOLoop->one_tick until $finished;
    Mojo::IOLoop->timer(0.1 => sub { Mojo::IOLoop->stop });
    Mojo::IOLoop->start;
    ok $num < 10, 'no more messages';
    is $finished, 1, 'finish event has been emitted once';
  };
};

subtest 'Ping/pong' => sub {
  my $pong;
  $ua->websocket(
    '/echo' => sub {
      my ($ua, $tx) = @_;
      $tx->on(
        frame => sub {
          my ($tx, $frame) = @_;
          return unless $frame->[4] == 10;
          $pong = $frame->[5];
          $tx->finish;
        }
      );
      $tx->on(finish => sub { Mojo::IOLoop->stop });
      $tx->send([1, 0, 0, 0, 9, 'test']);
    }
  );
  Mojo::IOLoop->start;
  is $pong, 'test', 'received pong with payload';
};

subtest 'Ping with payload that is too large' => sub {
  my ($code, $pong);
  $ua->websocket(
    '/echo' => sub {
      my ($ua, $tx) = @_;
      $tx->on(frame  => sub { $pong = 1 if pop->[4] == 10 });
      $tx->on(finish => sub { $code = $_[1]; Mojo::IOLoop->stop });
      $tx->send([1, 0, 0, 0, 9, 'x' x 126]);
    }
  );
  Mojo::IOLoop->start;
  is $code, 1002, 'right status';
  ok !$pong, 'no pong received';
};

subtest 'Ping flood without reading pongs' => sub {
  my $ping = build_frame(1, 1, 0, 0, 0, 9, 'x' x 125);
  Mojo::IOLoop->client(
    {port => $ua->server->nb_url->port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->stop;
      $stream->handle->setsockopt(SOL_SOCKET, SO_RCVBUF, 4096);
      $stream->write("GET /flood HTTP/1.1\x0d\x0a"
          . "Connection: Upgrade\x0d\x0a"
          . "Upgrade: websocket\x0d\x0a"
          . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\x0d\x0a"
          . "Sec-WebSocket-Version: 13\x0d\x0a\x0d\x0a");
      $stream->write($ping x 80000);
      Mojo::IOLoop->timer(1 => sub { $stream->close; Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  ok $flood_frames > 0,        'frames have been received';
  ok $flood_waiting < 1048576, 'pong responses do not pile up';
};

done_testing();
