use Mojo::Base -strict;

BEGIN {
  $ENV{MOJO_MODE}    = 'development';
  $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll';
}

use Test::More;
use Mojo::Exception;
use Mojo::Log;
use Mojolicious::Lite;
use Test::Mojo;

# No real templates
app->renderer->paths->[0] = app->home->child('does_not_exist');

# Logger
app->log->handle(undef);
app->log->level($ENV{MOJO_LOG_LEVEL} = 'debug');
my $log = '';
app->log->on(message => sub { shift; $log .= join ':', @_ });

helper dead_helper => sub { die "dead helper!\n" };

app->renderer->add_handler(dead => sub { die "dead handler!\n" });

# Custom rendering for missing "txt" template
hook before_render => sub {
  my ($c, $args) = @_;
  return unless ($args->{template} // '') eq 'exception.development';
  my $stash     = $c->stash;
  my $exception = $stash->{snapshot}{exception};
  $args->{text} = "Missing template, $exception." if $args->{format} eq 'txt';
};

# Custom exception rendering for "txt"
hook before_render => sub {
  my ($c, $args) = @_;
  return unless ($args->{template} // '') eq 'exception';
  return unless $c->accepts('', 'txt');
  @$args{qw(text format)} = ($c->stash->{exception}, 'txt');
};

get '/logger' => sub {
  my $c     = shift;
  my $level = $c->param('level');
  my $msg   = $c->param('message');
  $c->app->log->$level($msg);
  $c->render(text => "$level: $msg");
};

get '/one_frame' => sub {
  my $c = shift;
  $c->reply->exception(Mojo::Exception->new('One frame')->frames([['main', 'foo.pl', 23, 'main::bar']]));
};

get '/custom_exception' => sub { die Mojo::Base->new };

get '/dead_template';

get '/dead_template_too' => [format => ['xml']];

get '/dead_handler' => [format => ['xml']] => {handler => 'dead'};

get '/dead_action_epl' => [format => ['xml']] => {handler => 'epl'} => sub {
  die "dead action epl!\n";
};

get '/dead_included_template';

get '/dead_template_with_layout';

get '/dead_action' => [format => ['xml', 'json']] => {format => undef} => sub { die "dead action!\n" };

get '/double_dead_action_☃' => sub {
  eval { die 'double dead action!' };
  die $@;
};

get '/trapped' => sub {
  my $c = shift;
  eval { die {foo => 'bar'} };
  $c->render(text => $@->{foo} || 'failed');
};

get '/missing_template' => [format => ['xml', 'json', 'txt']] => {exception => 'whatever', format => undef};

get '/missing_template/too' => sub {
  my $c = shift;
  $c->render('does_not_exist');
};

get '/missing_helper' => sub { shift->missing_helper };

# Dummy exception object
package MyException;
use Mojo::Base -base;
use overload '""' => sub { shift->error }, fallback => 1;

has 'error';

package main;

get '/trapped/too' => sub {
  my $c = shift;
  eval { die MyException->new(error => 'works') };
  $c->render(text => "$@" || 'failed');
};

# Reuse exception and snapshot
my ($exception, $snapshot);
hook after_dispatch => sub {
  my $c = shift;
  return unless $c->req->url->path->contains('/reuse/exception');
  $exception = $c->stash('exception');
  $snapshot  = $c->stash('snapshot');
};

# Custom exception handling
hook around_dispatch => sub {
  my ($next, $c) = @_;
  unless (eval { $next->(); 1 }) {
    die $@ unless $@ =~ /^CUSTOM\n/;
    $c->render(text => 'Custom handling works!');
  }
};

get '/reuse/exception' => {foo => 'bar'} => sub { die "Reusable exception.\n" };

get '/custom' => sub { die "CUSTOM\n" };

any '/user/<name:num>' => sub { shift->render(text => 'User') };

get '/txt/exception' => sub {
  my $c = shift;
  $c->exception_format('txt')->res->headers->header('X-Text' => $c->exception_format);
  die 'Text exception';
};

get '/dead_helper';

my $t = Test::Mojo->new;

subtest 'Missing error' => sub {
  my $c = $t->app->build_controller;
  $c->reply->exception(undef);
  like $c->res->body, qr/Exception!/, 'right result';

  $c = $t->app->build_controller;
  $c->reply->exception;
  like $c->res->body, qr/Exception!/, 'right result';

  $c = $t->app->build_controller;
  $c->reply->exception(Mojo::Exception->new);
  like $c->res->body, qr/Exception!/, 'right result';
};

subtest Debug => sub {
  $t->get_ok('/logger?level=debug&message=one')->status_is(200)->content_is('debug: one');
  like $log, qr/debug:one/, 'right result';
};

subtest Info => sub {
  $t->get_ok('/logger?level=info&message=two')->status_is(200)->content_is('info: two');
  like $log, qr/info:two/, 'right result';
};

subtest Warn => sub {
  $t->get_ok('/logger?level=warn&message=three')->status_is(200)->content_is('warn: three');
  like $log, qr/warn:three/, 'right result';
};

subtest Error => sub {
  $t->get_ok('/logger?level=error&message=four')->status_is(200)->content_is('error: four');
  like $log, qr/error:four/, 'right result';
};

subtest Fatal => sub {
  $t->get_ok('/logger?level=fatal&message=five')->status_is(200)->content_is('fatal: five');
  like $log, qr/fatal:five/, 'right result';
};

subtest '"debug.html.ep" route suggestion' => sub {
  $t->get_ok('/does_not_exist')
    ->status_is(404)
    ->element_exists('nav')
    ->element_exists('script[src^=/mojo/mojo.js?v=][type=module]')
    ->element_exists('.badge.name-generated')
    ->element_exists('#infos.collapse')
    ->element_exists('button[data-bs-target=#infos]')
    ->content_like(qr!/does_not_exist!);
};

subtest '"debug.html.ep" route suggestion' => sub {
  $t->post_ok('/does_not_exist')->status_is(404)->content_like(qr!/does_not_exist!);
};

subtest '"debug.html.ep" log' => sub {
  $t->app->log->history([]);

  subtest 'Log level' => sub {
    $t->get_ok('/dead_action')->status_is(500)->text_like('.mojo-terminal .mojo-log-error' => qr/dead action!/);
  };

  subtest 'Terminal colors' => sub {
    my $format = $t->app->log->format;
    $t->app->log->format(Mojo::Log->new(color => 1)->format);
    $t->get_ok('/dead_action')
      ->status_is(500)
      ->text_like('.mojo-terminal .mojo-log-error' => qr/dead action!/)
      ->content_unlike(qr/\e\[/);
    $t->app->log->format($format);
  };
};

subtest '"debug.html.ep" code preview' => sub {
  subtest 'Template and generated Perl code' => sub {
    $t->get_ok('/dead_template')
      ->status_is(500)
      ->text_is('.source-tabs button[data-bs-target=#context].active' => 'Template')
      ->text_is('.source-tabs button[data-bs-target=#insight]'        => 'Perl')
      ->text_like('#context.active .important code'       => qr/^% die/)
      ->text_like('#insight:not(.active) .important code' => qr/^ die/);
  };

  subtest 'Only one source' => sub {
    $t->get_ok('/dead_action')
      ->status_is(500)
      ->element_exists('#context.active .important')
      ->element_exists_not('.source-tabs')
      ->element_exists_not('#insight');
  };
};

subtest '"debug.html.ep" stack trace' => sub {
  subtest 'Many frames' => sub {
    $t->get_ok('/dead_helper')
      ->status_is(500)
      ->element_count_is('.mojo-frames > table tr', 5)
      ->element_exists('#frames tr')
      ->element_exists('button[data-bs-target=#frames]');
  };

  subtest 'One frame' => sub {
    $t->get_ok('/one_frame')
      ->status_is(500)
      ->text_is('.frame-name'      => 'main::bar')
      ->text_is('.frame-file'      => 'foo.pl')
      ->text_is('.frame-file span' => ':23')
      ->element_exists_not('#frames')
      ->element_exists_not('button[data-bs-target=#frames]');
  };
};

subtest '"debug.html.ep" request' => sub {
  $t->get_ok('/does_not_exist?foo=bar')
    ->status_is(404)
    ->text_is('#headers .mojo-bar' => 'Headers')
    ->text_is('#more .mojo-bar'    => 'Application')
    ->element_count_is('#more > table tr', 3)
    ->element_exists('#infos tr')
    ->text_like('#request code.language-perl' => qr/"foo" => "bar"/)
    ->text_is('#request code.nohighlight.empty' => '{}');
};

subtest '"debug.html.ep" routes' => sub {
  $t->get_ok('/does_not_exist')
    ->status_is(404)
    ->text_is('.failed-request'    => 'No route could generate a response for GET /does_not_exist')
    ->text_is('.route-placeholder' => '<name:num>')
    ->text_is('#routes pre.empty'  => '*');

  my $app = Mojolicious->new(mode => 'development');
  $app->log->level('fatal');
  $app->routes->get("/route$_") for 1 .. 12;
  $app->routes->get('/regex/:foo' => [foo => qr/[^<]+/]);
  $app->routes->any('/parent')->get('/:child')->name('nested');
  my $t = Test::Mojo->new($app);

  subtest 'Few routes' => sub {
    $t->get_ok('/does_not_exist')
      ->status_is(404)
      ->element_count_is('.route-list > table tr[data-route]', 15)
      ->element_exists('[data-depth=1][data-route="/parent/:child GET nested"]')
      ->text_like('[data-route^="/regex"] .route-regex' => qr/\Q[^<]+\E/)
      ->element_exists('.route-filter')
      ->element_exists_not('#more-routes');
  };

  subtest 'Many routes' => sub {
    $app->routes->get('/one_too_many');
    $t->get_ok('/does_not_exist')
      ->status_is(404)
      ->element_count_is('.route-list > table tr[data-route]', 15)
      ->element_count_is('#more-routes tr[data-route]',        1)
      ->element_exists('.route-filter')
      ->text_is('button[data-bs-target=#more-routes] .tap-more' => 'Show 1 more')
      ->text_is('button[data-bs-target=#more-routes] .tap-less' => 'Show less');
  };

  subtest 'WebSocket route' => sub {
    $app->routes->websocket('/socket')->name('socket');
    $t->get_ok('/does_not_exist')
      ->status_is(404)
      ->text_is('[data-route="/socket WebSocket socket"] .value pre' => 'WebSocket');
  };
};

subtest '"debug.html.ep" theme' => sub {
  subtest 'Light by default' => sub {
    $t->get_ok('/does_not_exist')
      ->status_is(404)
      ->element_exists('html[data-bs-theme=light]')
      ->element_exists('.theme-toggle[aria-checked=false]');
  };

  subtest 'Dark' => sub {
    $t->get_ok('/does_not_exist' => {Cookie => 'mojo_theme=dark'})
      ->status_is(404)
      ->element_exists('html[data-bs-theme=dark]')
      ->element_exists('.theme-toggle[aria-checked=true]');
  };

  subtest 'Unknown theme' => sub {
    $t->get_ok('/does_not_exist' => {Cookie => 'mojo_theme=unknown'})
      ->status_is(404)
      ->element_exists('html[data-bs-theme=light]');
  };
};

subtest 'Custom exception' => sub {
  $t->get_ok('/custom_exception')->status_is(500)->content_like(qr/Mojo::Base/);
};

subtest 'Dead template' => sub {
  $t->get_ok('/dead_template')->status_is(500)->content_like(qr/dead template!/)->content_like(qr/line 1/);
  like $log, qr/dead template!/, 'right result';
};

subtest 'Dead template with a different handler' => sub {
  $t->get_ok('/dead_template_too.xml')->status_is(500)->content_is("<very>bad</very>\n");
  like $log, qr/dead template too!/, 'right result';
};

subtest 'Dead handler' => sub {
  $t->get_ok('/dead_handler.xml')->status_is(500)->content_is("<very>bad</very>\n");
  like $log, qr/dead handler!/, 'right result';
};

subtest 'Dead action (with a different handler)' => sub {
  $t->get_ok('/dead_action_epl.xml')->status_is(500)->content_is("<very>bad</very>\n");
  like $log, qr/dead action epl!/, 'right result';
};

subtest 'Dead included template' => sub {
  $t->get_ok('/dead_included_template')->status_is(500)->content_like(qr/dead template!/)->content_like(qr/line 1/);
};

subtest 'Dead template with layout' => sub {
  $t->get_ok('/dead_template_with_layout')
    ->status_is(500)
    ->content_like(qr/dead template with layout!/)
    ->content_like(qr/line 2/)
    ->content_unlike(qr/Green/);
  like $log, qr/dead template with layout!/, 'right result';
};

subtest 'Dead action' => sub {
  $t->get_ok('/dead_action')
    ->status_is(500)
    ->content_type_is('text/html;charset=UTF-8')
    ->content_like(qr!get &#39;/dead_action&#39;!)
    ->content_like(qr/dead action!/)
    ->text_is('#error' => "dead action!\n");
  like $log, qr/dead action!/, 'right result';
};

subtest 'Dead action with different format' => sub {
  $t->get_ok('/dead_action.xml')->status_is(500)->content_type_is('application/xml')->content_is("<very>bad</very>\n");
};

subtest 'Dead action with unsupported format' => sub {
  $t->get_ok('/dead_action.json')
    ->status_is(500)
    ->content_type_is('text/html;charset=UTF-8')
    ->content_like(qr!get &#39;/dead_action&#39;!)
    ->content_like(qr/dead action!/);
};

subtest 'Dead action with custom exception rendering' => sub {
  $t->get_ok('/dead_action' => {Accept => 'text/plain'})
    ->status_is(500)
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_like(qr/^dead action!\n/);
};

subtest 'Action dies twice' => sub {
  $t->get_ok('/double_dead_action_☃')
    ->status_is(500)
    ->content_like(qr!get &#39;/double_dead_action_☃&#39;!)
    ->text_like('#trace .frame-file' => qr/lite_app\.t/)
    ->content_like(qr/double dead action!/);
};

subtest 'Trapped exception' => sub {
  $t->get_ok('/trapped')->status_is(200)->content_is('bar');
};

subtest 'Another trapped exception' => sub {
  $t->get_ok('/trapped/too')->status_is(200)->content_is('works');
};

subtest 'Custom exception handling' => sub {
  $t->get_ok('/custom')->status_is(200)->content_is('Custom handling works!');
};

subtest 'Exception in helper' => sub {
  $t->get_ok('/dead_helper')->status_is(500)->content_like(qr/dead helper!/);
};

subtest 'Missing template' => sub {
  $t->get_ok('/missing_template')
    ->status_is(500)
    ->content_type_is('text/html;charset=UTF-8')
    ->content_like(qr/Route without action and nothing to render/);
};

subtest 'Missing template with different format' => sub {
  $t->get_ok('/missing_template.xml')
    ->status_is(500)
    ->content_type_is('application/xml')
    ->content_is("<very>bad</very>\n");
};

subtest 'Missing template with unsupported format' => sub {
  $t->get_ok('/missing_template.json')
    ->status_is(500)
    ->content_type_is('text/html;charset=UTF-8')
    ->content_like(qr/Route without action and nothing to render/);
};

subtest 'Missing template with custom rendering' => sub {
  $t->get_ok('/missing_template.txt')
    ->status_is(500)
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_is('Missing template, whatever.');
};

subtest 'Missing template (failed rendering)' => sub {
  $t->get_ok('/missing_template/too')
    ->status_is(500)
    ->content_type_is('text/html;charset=UTF-8')
    ->content_like(qr/Could not render a response/);
};

subtest 'Missing helper (correct context)' => sub {
  $t->get_ok('/missing_helper')
    ->status_is(500)
    ->content_type_is('text/html;charset=UTF-8')
    ->content_like(qr/Server Error/)
    ->content_like(qr/shift-&gt;missing_helper/);
};

subtest 'Reuse exception' => sub {
  ok !$exception, 'no exception';
  ok !$snapshot,  'no snapshot';
  $t->get_ok('/reuse/exception')->status_is(500)->content_like(qr/Reusable exception/);
  isa_ok $exception, 'Mojo::Exception', 'right exception';
  like $exception, qr/Reusable exception/, 'right message';
  is $snapshot->{foo}, 'bar', 'right snapshot value';
  ok !$snapshot->{exception}, 'no exception in snapshot';
};

subtest 'JSON exceptions' => sub {
  $t->app->mode('development');
  is $t->app->exception_format('json')->exception_format, 'json', 'right exception format';
  $t->get_ok('/dead_template')
    ->status_is(500)
    ->content_type_is('application/json;charset=UTF-8')
    ->json_like('/error', qr/dead template!/);
  $t->get_ok('/does_not_exist')
    ->status_is(404)
    ->content_type_is('application/json;charset=UTF-8')
    ->json_is({error => 'Not Found'});
  my $stash;
  $t->app->hook(after_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/txt/exception')
    ->status_is(500)
    ->header_is('X-Text' => 'txt')
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_like(qr/Text exception/);
  ok $stash->{exception}, 'exception exists in stash';
  isa_ok $stash->{exception}, 'Mojo::Exception', 'is stash exception correct type?';

  $t->app->mode('production');
  $t->get_ok('/dead_template')
    ->status_is(500)
    ->content_type_is('application/json;charset=UTF-8')
    ->json_is({error => 'Internal Server Error'});
  $t->get_ok('/does_not_exist')
    ->status_is(404)
    ->content_type_is('application/json;charset=UTF-8')
    ->json_is({error => 'Not Found'});
};

subtest 'Text exceptions' => sub {
  $t->app->mode('development');
  is $t->app->exception_format('txt')->exception_format, 'txt', 'right exception format';
  $t->get_ok('/dead_template')
    ->status_is(500)
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_like(qr/dead template!/);
  $t->get_ok('/does_not_exist')->status_is(404)->content_type_is('text/plain;charset=UTF-8')->content_is('Not Found');
  my $stash;
  $t->app->hook(after_dispatch => sub { $stash = shift->stash });
  $t->get_ok('/txt/exception')
    ->status_is(500)
    ->header_is('X-Text' => 'txt')
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_like(qr/Text exception/);
  ok $stash->{exception}, 'exception exists in stash';
  isa_ok $stash->{exception}, 'Mojo::Exception', 'is stash exception correct type?';

  $t->app->mode('production');
  $t->get_ok('/dead_template')
    ->status_is(500)
    ->content_type_is('text/plain;charset=UTF-8')
    ->content_is('Internal Server Error');
  $t->get_ok('/does_not_exist')->status_is(404)->content_type_is('text/plain;charset=UTF-8')->content_is('Not Found');
};

subtest 'Bundled static files' => sub {
  $t->get_ok('/mojo/mojo.js')->status_is(200)->content_type_is('application/javascript');
  $t->get_ok('/mojo/mojo.css')->status_is(200)->content_type_is('text/css');

  $t->get_ok('/mojo/failraptor.png')->status_is(200)->content_type_is('image/png');
  $t->get_ok('/mojo/logo.png')->status_is(200)->content_type_is('image/png');
  $t->get_ok('/mojo/logo-white.png')->status_is(200)->content_type_is('image/png');
  $t->get_ok('/mojo/logo-white-2x.png')->status_is(200)->content_type_is('image/png');
  $t->get_ok('/mojo/noraptor.png')->status_is(200)->content_type_is('image/png');
  $t->get_ok('/mojo/notfound.png')->status_is(200)->content_type_is('image/png');
};

done_testing();

__DATA__
@@ layouts/green.html.ep
Green<%= content %>

@@ dead_template.html.ep
% die 'dead template!';

@@ dead_template_too.xml.epl
% die 'dead template too!';

@@ dead_included_template.html.ep
this
%= include 'dead_template'
works!

@@ dead_template_with_layout.html.ep
% layout 'green';
% die 'dead template with layout!';

@@ exception.development.xml.ep
<very>bad</very>

@@ dead_helper.html.ep
% dead_helper;
