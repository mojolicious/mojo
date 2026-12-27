use Mojo::Base -strict;

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

use Test::Mojo;
use Test::More;
use Mojolicious::Lite;

get '/events' => sub {
  my $c = shift;
  $c->write_sse({text => 'One', id => 24});
  $c->write_sse({text => 'Two'});
  $c->finish;
};

post '/delayed' => sub {
  my $c = shift;
  $c->write_sse({type => 'test', text => 'One'});
  Mojo::IOLoop->timer(
    1 => sub {
      $c->write_sse(
        {type => 'test', text => 'Two'} => sub {
          my $c = shift;
          $c->finish;
        }
      );
    }
  );
};

get '/infinite' => sub {
  my $c = shift;
  $c->write_sse;
  my $id = Mojo::IOLoop->recurring(
    0.1 => sub {
      $c->write_sse({type => 'time', text => time});
    }
  );
  $c->tx->on(finish => sub { Mojo::IOLoop->remove($id) });
};

get '/redirect' => sub {
  my $c = shift;
  $c->redirect_to('/infinite');
};

get '/chunked' => sub {
  my $c = shift;
  $c->res->headers->content_type('text/event-stream');
  $c->write_chunk(
    "data: One\n\nda" => sub {
      shift->write_chunk("ta: Two\n\n" => sub { shift->write_chunk('') });
    }
  );
};

get '/compressed' => sub {
  my $c = shift;
  $c->res->headers->content_type('text/event-stream');
  $c->render(data => join '', map {"data: $_\n\n"} 1 .. 3);
};

get '/silent' => sub {
  my $c = shift;
  $c->inactivity_timeout(0);
  $c->write_sse({text => 'One'});
};

get '/promises/invalid' => sub {
  my $c = shift;
  eval { $c->write_sse_p({type => "in\nvalid", text => 'One'}) };
  $c->render(text => $@ ? 'Exception' : 'No exception');
};

get '/promises' => sub {
  my $c = shift;
  $c->write_sse_p->then(sub { $c->write_sse_p({text => 'One'}) })
    ->then(sub { $c->write_sse_p({text => 'Two'}) })
    ->then(sub { $c->finish });
};

my $t = Test::Mojo->new;
$t->ua->max_redirects(10);

subtest 'Basic SSE connection' => sub {
  $t->get_sse_ok('/events')->status_is(200)->content_type_is('text/event-stream')->sse_ok->sse_type_is('message')
    ->sse_text_is('One')
    ->sse_text_isnt('Two')
    ->sse_id_is(24)
    ->sse_id_isnt(25)
    ->sse_ok->sse_type_is('message')
    ->sse_type_isnt('foo')
    ->sse_text_is('Two')
    ->sse_finished_ok;
  $t->get_sse_ok('/events')->status_is(200)->sse_ok->sse_type_is('message')
    ->sse_text_is('One')
    ->sse_ok->sse_type_is('message')->sse_text_is('Two')->sse_finished_ok;
};

subtest 'Delayed events' => sub {
  $t->post_sse_ok('/delayed')->status_is(200)->sse_ok->sse_type_is('test')
    ->sse_text_is('One')
    ->sse_ok->sse_type_is('test')->sse_text_is('Two')->sse_finished_ok;
};

subtest 'Infinite stream of events' => sub {
  $t->get_sse_ok('/infinite')->status_is(200)->sse_ok->sse_type_is('time')
    ->sse_text_like(qr/\d+/)
    ->sse_text_unlike(qr/test/)
    ->sse_ok->sse_type_is('time')->sse_text_like(qr/\d+/)->sse_ok->sse_type_is('time')
    ->sse_text_like(qr/\d+/)
    ->sse_finish_ok;
};

subtest 'Early finish' => sub {
  $t->get_sse_ok('/events')->status_is(200)->sse_ok->sse_type_is('message')->sse_text_is('One')->sse_finish_ok;
};

subtest 'Early finish without more events' => sub {
  my $timeout = $t->ua->inactivity_timeout;
  $t->ua->inactivity_timeout(5);
  $t->get_sse_ok('/silent')->status_is(200)->sse_ok->sse_text_is('One')->sse_finish_ok;
  is $t->tx->error->{message}, 'Interrupted by Test::Mojo', 'right error';
  $t->ua->inactivity_timeout($timeout);
};

subtest 'Follow redirect' => sub {
  $t->get_sse_ok('/redirect')->status_is(200)->sse_ok->sse_type_is('time')
    ->sse_text_like(qr/\d+/)
    ->sse_ok->sse_type_is('time')->sse_text_like(qr/\d+/)->sse_finish_ok;
};

subtest 'Chunked stream of events' => sub {
  $t->get_sse_ok('/chunked')->status_is(200)->sse_ok->sse_text_is('One')->sse_ok->sse_text_is('Two')->sse_finished_ok;
};

subtest 'Promises' => sub {
  $t->get_sse_ok('/promises')->status_is(200)->content_type_is('text/event-stream')->sse_ok->sse_text_is('One')
    ->sse_ok->sse_text_is('Two')->sse_finished_ok;

  subtest 'Invalid event' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, shift };
    $t->get_ok('/promises/invalid')->status_is(200)->content_is('Exception');
    is_deeply \@warnings, [], 'no warnings';
  };
};

subtest 'Compressed stream of events' => sub {
  my $size = $t->app->renderer->min_compress_size;
  $t->app->renderer->min_compress_size(1);
  $t->get_sse_ok('/compressed')->status_is(200)->header_is(Vary => 'Accept-Encoding')->sse_ok->sse_text_is(1)
    ->sse_ok->sse_text_is(2)->sse_ok->sse_text_is(3)->sse_finished_ok;
  $t->app->renderer->min_compress_size($size);
};

done_testing();
