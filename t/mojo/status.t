use Mojo::Base -strict, -signatures;

use Test::More;
use Mojo::HTTP::Status qw(:all);
use Mojolicious;
use Test::Mojo;

subtest 'Exports' => sub {
  ok @Mojo::HTTP::Status::EXPORT_OK > 60, 'many names exportable';
  ok !@Mojo::HTTP::Status::EXPORT,        'nothing exported by default';
  is_deeply $Mojo::HTTP::Status::EXPORT_TAGS{all}, \@Mojo::HTTP::Status::EXPORT_OK, 'right :all tag';
  like $_, qr/^(?:HTTP_[A-Z0-9_]+|status_name)$/, "valid name $_" for @Mojo::HTTP::Status::EXPORT_OK;
};

subtest 'Values' => sub {
  is HTTP_CONTINUE,                        100, 'right value';
  is HTTP_EARLY_HINTS,                     103, 'right value';
  is HTTP_OK,                              200, 'right value';
  is HTTP_CREATED,                         201, 'right value';
  is HTTP_ACCEPTED,                        202, 'right value';
  is HTTP_NO_CONTENT,                      204, 'right value';
  is HTTP_IM_USED,                         226, 'right value';
  is HTTP_MOVED_PERMANENTLY,               301, 'right value';
  is HTTP_FOUND,                           302, 'right value';
  is HTTP_NOT_MODIFIED,                    304, 'right value';
  is HTTP_PERMANENT_REDIRECT,              308, 'right value';
  is HTTP_BAD_REQUEST,                     400, 'right value';
  is HTTP_UNAUTHORIZED,                    401, 'right value';
  is HTTP_FORBIDDEN,                       403, 'right value';
  is HTTP_NOT_FOUND,                       404, 'right value';
  is HTTP_CONFLICT,                        409, 'right value';
  is HTTP_IM_A_TEAPOT,                     418, 'right value';
  is HTTP_UNPROCESSABLE_CONTENT,           422, 'right value';
  is HTTP_TOO_MANY_REQUESTS,               429, 'right value';
  is HTTP_UNAVAILABLE_FOR_LEGAL_REASONS,   451, 'right value';
  is HTTP_INTERNAL_SERVER_ERROR,           500, 'right value';
  is HTTP_BAD_GATEWAY,                     502, 'right value';
  is HTTP_SERVICE_UNAVAILABLE,             503, 'right value';
  is HTTP_NETWORK_AUTHENTICATION_REQUIRED, 511, 'right value';
};

subtest 'All constants are valid status codes' => sub {
  for my $export (grep {/^HTTP_/} @Mojo::HTTP::Status::EXPORT_OK) {
    my $code = Mojo::HTTP::Status->can($export)->();
    like $code, qr/^[1-5]\d\d$/, "$export is a three-digit code";
  }
};

subtest 'Aliases' => sub {
  is HTTP_PAYLOAD_TOO_LARGE,               413, 'right value';
  is HTTP_REQUEST_ENTITY_TOO_LARGE,        413, 'right value';
  is HTTP_CONTENT_TOO_LARGE,               413, 'right value';
  is HTTP_REQUESTED_RANGE_NOT_SATISFIABLE, 416, 'right value';
  is HTTP_UNPROCESSABLE_ENTITY,            422, 'right value';
};

subtest 'status_name' => sub {
  is status_name(200), 'OK',                    'right name';
  is status_name(201), 'CREATED',               'right name';
  is status_name(404), 'NOT_FOUND',             'right name';
  is status_name(413), 'CONTENT_TOO_LARGE',     'right canonical name';
  is status_name(422), 'UNPROCESSABLE_CONTENT', 'right canonical name';
  is status_name(306), undef,                   'unused code';
  is status_name(999), undef,                   'unknown code';
};

subtest 'Constants' => sub {
  is prototype(\&Mojo::HTTP::Status::HTTP_OK), '', 'constant has empty prototype';
  eval q{ use strict; my $x = HTTP_CREATD; 1 };
  ok $@, 'misspelled constant is a compile error';
};

subtest 'Integration' => sub {
  my $app = Mojolicious->new;
  $app->log->level('fatal');
  my $r = $app->routes;
  $r->get('/ok')->to(cb => sub ($c) { $c->render(text => 'ok', status => HTTP_OK) });
  $r->post('/items')->to(cb => sub ($c) { $c->render(json => {id => 1}, status => HTTP_CREATED) });
  $r->delete('/items/1')->to(cb => sub ($c) { $c->rendered(HTTP_NO_CONTENT) });
  $r->get('/teapot')->to(cb => sub ($c) { $c->render(text => 'tea', status => HTTP_IM_A_TEAPOT) });
  $r->get('/bad')->to(cb => sub ($c) { $c->render(json => {error => 'x'}, status => HTTP_UNPROCESSABLE_CONTENT) });

  my $t = Test::Mojo->new($app);
  $t->get_ok('/ok')->status_is(HTTP_OK)->content_is('ok');
  $t->post_ok('/items')->status_is(HTTP_CREATED)->json_is('/id' => 1);
  $t->delete_ok('/items/1')->status_is(HTTP_NO_CONTENT)->content_is('');
  $t->get_ok('/teapot')->status_is(HTTP_IM_A_TEAPOT);
  $t->get_ok('/bad')->status_is(HTTP_UNPROCESSABLE_CONTENT)->json_has('/error');
  $t->get_ok('/missing')->status_is(HTTP_NOT_FOUND);
};

done_testing();
