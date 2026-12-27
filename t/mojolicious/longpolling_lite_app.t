use Mojo::Base -strict;

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

use Test::Mojo;
use Test::More;
use Mojo::IOLoop;
use Mojo::Promise;
use Mojolicious::Lite;

package MyTestApp::Controller;
use Mojo::Base 'Mojolicious::Controller';

sub DESTROY { shift->stash->{destroyed} = 1 }

package main;

app->controller_class('MyTestApp::Controller');

get '/write' => sub {
  my $c = shift;
  $c->res->headers->connection('close');
  $c->on(finish => sub { shift->stash->{finished}++ });
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->finish('this was short.');
};

get '/write/length' => sub {
  my $c = shift;
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->res->headers->content_length(25);
  $c->write('this was short and plain.');
};

get '/write/nolength' => sub {
  my $c = shift;
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->write('this was short and had no length.');
  $c->write('');
};

get '/longpoll/chunked' => sub {
  my $c = shift;
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->write_chunk('hi ');
  my $id = Mojo::IOLoop->timer(
    0.25 => sub {
      $c->write_chunk(
        'there,' => sub {
          shift->write_chunk(' whats up?' => sub { shift->finish });
        }
      );
    }
  );
  $c->on(
    finish => sub {
      shift->stash->{finished}++;
      Mojo::IOLoop->remove($id);
    }
  );
};

get '/longpoll/length' => sub {
  my $c = shift;
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->res->headers->content_length(25);
  $c->write('hi ');
  Mojo::IOLoop->timer(
    0.25 => sub {
      $c->on(finish => sub { shift->stash->{finished}++ });
      $c->write(
        'there plain,' => sub {
          shift->write(' whats up?' => sub { shift->stash->{drain}++ });
        }
      );
    }
  );
};

get '/longpoll/nolength' => sub {
  my $c = shift;
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->write('hi ');
  Mojo::IOLoop->timer(
    0.25 => sub {
      $c->write(
        'there,' => sub {
          shift->write(' what length?' => sub { $c->finish });
        }
      );
    }
  );
};

get '/longpoll/order' => sub {
  my $c = shift;
  $c->write_chunk(
    'First, ' => sub {
      my $c = shift;
      $c->stash->{order} -= 1;
      $c->write_chunk('second, ' => sub { shift->finish('third!') });
    }
  );
  $c->stash->{order} = 2;
};

get '/longpoll/static' => sub {
  my $c = shift;
  $c->cookie(bar => 'baz');
  $c->session(foo => 'bar');
  Mojo::IOLoop->timer(0.25 => sub { $c->reply->static('hello.txt') });
};

get '/longpoll/dynamic' => sub {
  my $c = shift;
  Mojo::IOLoop->timer(
    0.25 => sub {
      $c->res->code(201);
      $c->cookie(baz => 'yada');
      $c->res->body('Dynamic!');
      $c->rendered;
    }
  );
};

get '/stream' => sub {
  my $c = shift;
  my $i = 0;
  my $drain;
  $drain = sub {
    my $c = shift;
    return $c->finish if $i >= 10;
    $c->write_chunk($i++, $drain);
    $c->stash->{subscribers} += @{Mojo::IOLoop->stream($c->tx->connection)->subscribers('drain')};
  };
  $c->$drain;
};

get '/promises/write' => sub {
  my $c = shift;
  $c->res->headers->content_length(6);
  $c->write_p('Hel')->then(sub { $c->write_p('lo!') });
};

get '/promises/write_chunk' => sub {
  my $c = shift;
  my $i = 0;
  $c->on(finish => sub { });
  my $next = sub {
    $c->stash->{subscribers} = @{$c->tx->subscribers('finish')};
    return $i >= 10 ? $c->finish : $c->write_chunk_p($i++)->then(__SUB__);
  };
  $next->();
};

get '/promises/closed' => sub {
  my $c = shift;
  $c->write_chunk_p('Hello')->catch(sub { $c->stash->{error} = shift });
  Mojo::IOLoop->stream($c->tx->connection)->close;
};

get '/promises/unhandled' => sub {
  my $c       = shift;
  my $promise = $c->write_chunk_p('Hello');
  Mojo::IOLoop->stream($c->tx->connection)->close;
  return $promise;
};

get '/promises/exception' => sub {
  my $c       = shift;
  my $promise = Mojo::Promise->new;
  $c->on(
    finish => sub {
      Mojo::IOLoop->timer(0 => sub { $promise->reject('Too late') });
    }
  );
  $c->write_chunk('hello');
  return $promise;
};

get '/interrupted' => sub {
  shift->write_chunk('Hello');
  die 'Interrupted right away';
};

get '/promises/interrupted' => sub {
  my $c = shift;
  return $c->write_chunk_p('Hello')->then(sub { die 'Interrupted' });
};

get '/render' => sub {
  my $c      = shift;
  my $stream = Mojo::IOLoop->stream($c->tx->connection);
  $c->on(finish => sub { shift->stash->{writing} = $stream->is_writing });
  $c->render_later;
  Mojo::IOLoop->next_tick(sub { $c->render(msg => 'Finish!') });
};

get '/too_long' => sub {
  my $c = shift;
  $c->res->code(200);
  $c->res->headers->content_type('text/plain');
  $c->res->headers->content_length(17);
  $c->write('Waiting forever!');
};

my $t = Test::Mojo->new;

subtest 'Stream without delay and finish' => sub {
  my $logs = $t->app->log->capture('trace');
  my $stash;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/write')
    ->status_is(200)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->content_type_is('text/plain')
    ->content_is('this was short.');
  Mojo::IOLoop->one_tick until $stash->{finished};
  ok !$t->tx->kept_alive, 'connection was not kept alive';
  ok !$t->tx->keep_alive, 'connection will not be kept alive';
  is $stash->{finished}, 1, 'finish event has been emitted once';
  ok $stash->{destroyed}, 'controller has been destroyed';
  unlike $logs, qr/Nothing has been rendered, expecting delayed response/, 'right message';
  undef $logs;
};

subtest 'Stream without delay and content length' => sub {
  $t->get_ok('/write/length')
    ->status_is(200)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->content_type_is('text/plain')
    ->content_is('this was short and plain.');
  ok !$t->tx->kept_alive, 'connection was not kept alive';
  ok $t->tx->keep_alive,  'connection will be kept alive';
};

subtest 'Stream without delay and empty write' => sub {
  $t->get_ok('/write/nolength')
    ->status_is(200)
    ->header_is(Server           => 'Mojolicious (Perl)')
    ->header_is('Content-Length' => undef)
    ->content_type_is('text/plain')
    ->content_is('this was short and had no length.');
  ok $t->tx->kept_alive,  'connection was kept alive';
  ok !$t->tx->keep_alive, 'connection will not be kept alive';
};

subtest 'Chunked response with delay' => sub {
  my $stash = undef;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/longpoll/chunked')
    ->status_is(200)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->content_type_is('text/plain')
    ->content_is('hi there, whats up?');
  Mojo::IOLoop->one_tick until $stash->{finished};
  ok !$t->tx->kept_alive, 'connection was not kept alive';
  ok $t->tx->keep_alive,  'connection will be kept alive';
  is $stash->{finished}, 1, 'finish event has been emitted once';
  ok $stash->{destroyed}, 'controller has been destroyed';
};

subtest 'Interrupted by closing the connection' => sub {
  my $stash = undef;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  my $port = $t->ua->server->url->port;
  Mojo::IOLoop->client(
    {port => $port} => sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(read => sub { shift->close });
      $stream->write("GET /longpoll/chunked HTTP/1.1\x0d\x0a\x0d\x0a");
    }
  );
  Mojo::IOLoop->one_tick until $stash->{finished};
  is $stash->{finished}, 1, 'finish event has been emitted once';
  ok $stash->{destroyed}, 'controller has been destroyed';
};

subtest 'Interrupted by raising an error' => sub {
  my $tx     = $t->ua->build_tx(GET => '/longpoll/chunked');
  my $buffer = '';
  $tx->res->content->unsubscribe('read')->on(
    read => sub {
      my ($content, $chunk) = @_;
      $buffer .= $chunk;
      $tx->res->error({message => 'Interrupted'}) if length $buffer == 3;
    }
  );
  $t->ua->start($tx);
  is $tx->res->code,             200,           'right status';
  is $tx->res->error->{message}, 'Interrupted', 'right error';
  is $buffer,                    'hi ',         'right content';
};

subtest 'Stream with delay and content length' => sub {
  my $stash = undef;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/longpoll/length')
    ->status_is(200)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->content_type_is('text/plain')
    ->content_is('hi there plain, whats up?');
  is $stash->{drain}, 1, 'drain event has been emitted once';
};

subtest 'Stream with delay and finish' => sub {
  $t->get_ok('/longpoll/nolength')
    ->status_is(200)
    ->header_is(Server           => 'Mojolicious (Perl)')
    ->header_is('Content-Length' => undef)
    ->content_type_is('text/plain')
    ->content_is('hi there, what length?');
  ok !$t->tx->keep_alive, 'connection will not be kept alive';
};

subtest 'The drain event should be emitted on the next reactor tick' => sub {
  my $stash = undef;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/longpoll/order')
    ->status_is(200)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->content_is('First, second, third!');
  is $stash->{order}, 1, 'the drain event was emitted on the next reactor tick';
};

subtest 'Static file with cookies and session' => sub {
  my $logs = $t->app->log->capture('trace');
  $t->get_ok('/longpoll/static')
    ->status_is(200)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->header_like('Set-Cookie' => qr/bar=baz/)
    ->header_like('Set-Cookie' => qr/mojolicious=/)
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_is("Hello Mojo from a static file!\n");
  like $logs, qr/Nothing has been rendered, expecting delayed response/, 'right message';
  undef $logs;
};

subtest 'Custom response' => sub {
  $t->get_ok('/longpoll/dynamic')
    ->status_is(201)
    ->header_is(Server => 'Mojolicious (Perl)')
    ->header_like('Set-Cookie' => qr/baz=yada/)
    ->content_is('Dynamic!');
};

subtest 'Chunked response streaming with drain event' => sub {
  my $stash = undef;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/stream')->status_is(200)->header_is(Server => 'Mojolicious (Perl)')->content_is('0123456789');
  is $stash->{subscribers}, 0, 'no leaking subscribers';
  ok $stash->{destroyed}, 'controller has been destroyed';
};

subtest 'Promises' => sub {
  my $stash;
  my $disconnect = sub {
    my $path = shift;
    $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
    my $tx = $t->ua->build_tx(GET => $path);
    $tx->res->content->once(read => sub { Mojo::IOLoop->remove($tx->connection) });
    $t->ua->start_p($tx)->catch(sub { })->wait;
    Mojo::IOLoop->one_tick until $stash->{destroyed};
  };

  subtest 'Write' => sub {
    $t->get_ok('/promises/write')->status_is(200)->content_is('Hello!');
  };

  subtest 'Write chunks' => sub {
    $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
    $t->get_ok('/promises/write_chunk')->status_is(200)->content_is('0123456789');
    is $stash->{subscribers}, 1, 'no leaking subscribers';
    Mojo::IOLoop->one_tick until $stash->{destroyed};
    ok !$stash->{error}, 'no error';
  };

  subtest 'Connection closed before everything has been written' => sub {
    $disconnect->('/promises/closed');
    like $stash->{error}, qr/^Connection closed/, 'right error';
  };

  subtest 'Exception after content has been written' => sub {
    my $logs = $t->app->log->capture('error');
    my $tx   = $t->ua->get('/promises/interrupted');
    is $tx->res->body,        'Hello',                      'right content';
    is $tx->error->{message}, 'Premature connection close', 'right error';
    like $logs, qr/Interrupted/, 'exception has been logged';
  };

  subtest 'Exception before content has been written' => sub {
    my $logs = $t->app->log->capture('error');
    my $size = $t->app->renderer->min_compress_size;
    $t->app->renderer->min_compress_size(1);
    my $tx = $t->ua->get('/interrupted');
    $t->app->renderer->min_compress_size($size);
    is $tx->res->code,                500,     'right status';
    is $tx->res->headers->connection, 'close', 'connection will be closed';
    is $tx->res->body,                'Hello', 'right content';
    like $logs, qr/Interrupted right away/, 'exception has been logged';
  };

  subtest 'Exception after connection has been closed' => sub {
    my $logs = $t->app->log->capture('trace');
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, shift };
    $disconnect->('/promises/exception');
    like $logs,   qr/\[error\].*Too late/, 'exception has been logged';
    unlike $logs, qr/Rendering template/,  'nothing has been rendered';
    is_deeply \@warnings, [], 'no warnings';
  };

  subtest 'Closed connection is not an error' => sub {
    my $logs = $t->app->log->capture('debug');
    $disconnect->('/promises/unhandled');
    like $logs,   qr/\[debug\].*Connection closed/, 'exception has been logged';
    unlike $logs, qr/\[error\]/,                    'no errors';
  };
};

subtest 'Rendering of template' => sub {
  my $stash = undef;
  $t->app->plugins->once(before_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/render')->status_is(200)->header_is(Server => 'Mojolicious (Perl)')->content_is('Finish!');
  Mojo::IOLoop->one_tick until $stash->{destroyed};
  ok !$stash->{writing},  'finish event timing is right';
  ok $stash->{destroyed}, 'controller has been destroyed';
};

subtest 'Request timeout' => sub {
  my $tx = $t->ua->request_timeout(0.5)->get('/too_long');
  is $tx->error->{message}, 'Request timeout', 'right error';
  $t->ua->request_timeout(0);
};

subtest 'Inactivity timeout' => sub {
  my $tx = $t->ua->inactivity_timeout(0.5)->get('/too_long');
  is $tx->error->{message}, 'Inactivity timeout', 'right error';
  $t->ua->inactivity_timeout(20);
};

done_testing();

__DATA__
@@ render.html.ep
<%= $msg %>\
