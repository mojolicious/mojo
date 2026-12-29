use Mojo::Base -strict;

use Test::More;
use Mojo::ByteStream qw(b);
use Mojolicious::Routes::Pattern;

# Text pattern (optimized)
my $pattern = Mojolicious::Routes::Pattern->new('/test/123');
is_deeply $pattern->match('/test/123'), {}, 'right structure';
is_deeply $pattern->match('/test'), undef, 'no result';
is $pattern->tree->[0][1], '/test/123', 'optimized pattern';

# Normal pattern with text, placeholders and a default value
$pattern = Mojolicious::Routes::Pattern->new->parse('/test/<controller>/:action');
$pattern->defaults({action => 'index'});
is_deeply $pattern->match('/test/foo/bar', 1), {controller => 'foo', action => 'bar'},   'right structure';
is_deeply $pattern->match('/test/foo'),        {controller => 'foo', action => 'index'}, 'right structure';
is_deeply $pattern->match('/test/foo/'),       {controller => 'foo', action => 'index'}, 'right structure';
ok !$pattern->match('/test/'), 'no result';
is $pattern->render({controller => 'foo'}), '/test/foo', 'right result';

# Optional placeholder in the middle
$pattern = Mojolicious::Routes::Pattern->new('/test<name>123');
$pattern->defaults({name => 'foo'});
is_deeply $pattern->match('/test123',    1), {name => 'foo'}, 'right structure';
is_deeply $pattern->match('/testbar123', 1), {name => 'bar'}, 'right structure';
ok !$pattern->match('/test/123'), 'no result';
is $pattern->render,                  '/testfoo123', 'right result';
is $pattern->render({name => 'bar'}), '/testbar123', 'right result';
$pattern->defaults({name => ''});
is_deeply $pattern->match('/test123', 1), {name => ''}, 'right structure';
is $pattern->render, '/test123', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/test/:name/123');
$pattern->defaults({name => 'foo'});
is_deeply $pattern->match('/test/123',     1), {name => 'foo'}, 'right structure';
is_deeply $pattern->match('/test/bar/123', 1), {name => 'bar'}, 'right structure';
ok !$pattern->match('/test'), 'no result';
is $pattern->render,                  '/test/foo/123', 'right result';
is $pattern->render({name => 'bar'}), '/test/bar/123', 'right result';

# Multiple optional placeholders in the middle
$pattern = Mojolicious::Routes::Pattern->new('/test/:a/123/:b/456');
$pattern->defaults({a => 'a', b => 'b'});
is_deeply $pattern->match('/test/123/456',     1), {a => 'a', b => 'b'}, 'right structure';
is_deeply $pattern->match('/test/c/123/456',   1), {a => 'c', b => 'b'}, 'right structure';
is_deeply $pattern->match('/test/123/c/456',   1), {a => 'a', b => 'c'}, 'right structure';
is_deeply $pattern->match('/test/c/123/d/456', 1), {a => 'c', b => 'd'}, 'right structure';
is $pattern->render, '/test/a/123/b/456', 'right result';
is $pattern->render({a => 'c'}),           '/test/c/123/b/456', 'right result';
is $pattern->render({b => 'c'}),           '/test/a/123/c/456', 'right result';
is $pattern->render({a => 'c', b => 'd'}), '/test/c/123/d/456', 'right result';

# Root
$pattern = Mojolicious::Routes::Pattern->new('/');
is $pattern->unparsed, undef, 'slash has been optimized away';
$pattern->defaults({action => 'index'});
ok !$pattern->match('/test/foo/bar'), 'no result';
is_deeply $pattern->match('/'), {action => 'index'}, 'right structure';
is $pattern->render,                       '',     'right result';
is $pattern->render({format => 'txt'}, 1), '.txt', 'right result';

# Regex in pattern
$pattern = Mojolicious::Routes::Pattern->new('/test/<controller>/:action/<id>', id => '\d+');
$pattern->defaults({action => 'index', id => 1});
is_deeply $pattern->match('/test/foo/bar/203'), {controller => 'foo', action => 'bar', id => 203}, 'right structure';
ok !$pattern->match('/test/foo/bar/baz'), 'no result';
is $pattern->render({controller => 'zzz', action => 'index', id => 13}), '/test/zzz/index/13', 'right result';
is $pattern->render({controller => 'zzz'}),                              '/test/zzz',          'right result';

# Quoted placeholders
$pattern = Mojolicious::Routes::Pattern->new('/<:controller>test/<action>');
$pattern->defaults({action => 'index'});
is_deeply $pattern->match('/footest/bar'), {controller => 'foo', action => 'bar'}, 'right structure';
is $pattern->render({controller => 'zzz', action => 'lala'}), '/zzztest/lala', 'right result';
ok !$pattern->match('/test/lala'), 'no result';

# Relaxed
$pattern = Mojolicious::Routes::Pattern->new('/test/#controller/:action');
is_deeply $pattern->match('/test/foo.bar/baz'), {controller => 'foo.bar', action => 'baz'}, 'right structure';
is $pattern->render({controller => 'foo.bar', action => 'baz'}), '/test/foo.bar/baz', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/test/<#groovy>');
is_deeply $pattern->match('/test/foo.bar'), {groovy => 'foo.bar'}, 'right structure';
is $pattern->defaults->{format},            undef,           'no value';
is $pattern->render({groovy => 'foo.bar'}), '/test/foo.bar', 'right result';

# Wildcard
$pattern = Mojolicious::Routes::Pattern->new('/test/<:controller>/<*action>');
is_deeply $pattern->match('/test/foo/bar.baz/yada'), {controller => 'foo', action => 'bar.baz/yada'}, 'right structure';
is $pattern->render({controller => 'foo', action => 'bar.baz/yada'}), '/test/foo/bar.baz/yada', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/tset/:controller/*action');
is_deeply $pattern->match('/tset/foo/bar.baz/yada'), {controller => 'foo', action => 'bar.baz/yada'}, 'right structure';
is $pattern->render({controller => 'foo', action => 'bar.baz/yada'}), '/tset/foo/bar.baz/yada', 'right result';

# Render false value
$pattern = Mojolicious::Routes::Pattern->new('/:id');
is $pattern->render({id => 0}), '/0', 'right result';

# Regex in path
$pattern = Mojolicious::Routes::Pattern->new('/:test');
is_deeply $pattern->match('/test(test)(\Qtest\E)('), {test => 'test(test)(\Qtest\E)('}, 'right structure';
is $pattern->render({test => '23'}), '/23', 'right result';

# Regex in pattern
$pattern = Mojolicious::Routes::Pattern->new('/.+<:test>');
is_deeply $pattern->match('/.+test'), {test => 'test'}, 'right structure';
is $pattern->render({test => '23'}), '/.+23', 'right result';

# Unusual values
$pattern = Mojolicious::Routes::Pattern->new('/:test');
my $value = b('abc%E4cba')->url_unescape->to_string;
is_deeply $pattern->match("/$value"), {test => $value}, 'right structure';
is $pattern->render({test => $value}), "/$value", 'right result';
$value = b('abc%FCcba')->url_unescape->to_string;
is_deeply $pattern->match("/$value"), {test => $value}, 'right structure';
is $pattern->render({test => $value}), "/$value", 'right result';
$value = b('abc%DFcba')->url_unescape->to_string;
is_deeply $pattern->match("/$value"), {test => $value}, 'right structure';
is $pattern->render({test => $value}), "/$value", 'right result';
$value = b('abc%24cba')->url_unescape->to_string;
is_deeply $pattern->match("/$value"), {test => $value}, 'right structure';
is $pattern->render({test => $value}), "/$value", 'right result';
$value = b('abc%20cba')->url_unescape->to_string;
is_deeply $pattern->match("/$value"), {test => $value}, 'right structure';
is $pattern->render({test => $value}), "/$value", 'right result';

# Format detection
$pattern = Mojolicious::Routes::Pattern->new('/test');
$pattern->defaults({action => 'index'});
$pattern->constraints({format => 1});
ok !$pattern->regex, 'no regex';
is_deeply $pattern->match('/test.xml', 1), {action => 'index', format => 'xml'}, 'right structure';
ok $pattern->regex, 'regex has been compiled on demand';
$pattern = Mojolicious::Routes::Pattern->new('/test.json');
$pattern->defaults({action => 'index'});
ok !$pattern->regex, 'no regex';
is_deeply $pattern->match('/test.json'), {action => 'index'}, 'right structure';
ok $pattern->regex, 'regex has been compiled on demand';
is_deeply $pattern->match('/test.json', 1), {action => 'index'}, 'right structure';
ok !$pattern->match('/test.xml'), 'no result';
ok !$pattern->match('/test'),     'no result';

# Formats without detection
$pattern = Mojolicious::Routes::Pattern->new('/test');
$pattern->defaults({action => 'index'});
ok !$pattern->regex,              'no regex';
ok !$pattern->match('/test.xml'), 'no result';
ok $pattern->regex,               'regex has been compiled on demand';
is_deeply $pattern->match('/test'), {action => 'index'}, 'right structure';

# Format detection disabled
$pattern = Mojolicious::Routes::Pattern->new('/test', format => 0);
$pattern->defaults({action => 'index'});
ok !$pattern->regex, 'no regex';
is_deeply $pattern->match('/test', 1), {action => 'index'}, 'right structure';
ok $pattern->regex,                  'regex has been compiled on demand';
ok !$pattern->match('/test.xml', 1), 'no result';

# Special pattern for disabling format detection
$pattern = Mojolicious::Routes::Pattern->new(format => 0);
is $pattern->constraints->{format}, 0, 'right value';
$pattern->defaults({action => 'index'});
is_deeply $pattern->match('/', 1), {action => 'index'}, 'right structure';
ok !$pattern->match('/.xml', 1), 'no result';

# Versioned pattern
$pattern = Mojolicious::Routes::Pattern->new('/:test/v1.0');
$pattern->defaults({action => 'index', format => 'html'});
my $result = $pattern->match('/foo/v1.0', 1);
is_deeply $result, {test => 'foo', action => 'index', format => 'html'}, 'right structure';
is $pattern->render($result), '/foo/v1.0', 'right result';
is $pattern->render($result,                     1), '/foo/v1.0.html', 'right result';
is $pattern->render({%$result, format => undef}, 1), '/foo/v1.0',      'right result';

# Versioned pattern with format
$pattern = Mojolicious::Routes::Pattern->new('/:test/v1.0');
$pattern->defaults({action => 'index', format => 'html'});
$pattern->constraints({format => ['txt']});
$result = $pattern->match('/foo/v1.0.txt', 1);
is_deeply $result, {test => 'foo', action => 'index', format => 'txt'}, 'right structure';
is $pattern->render($result),    '/foo/v1.0',     'right result';
is $pattern->render($result, 1), '/foo/v1.0.txt', 'right result';
ok !$pattern->match('/foo/v2.0', 1), 'no result';

# Special placeholder names
$pattern = Mojolicious::Routes::Pattern->new('/:');
$result  = $pattern->match('/foo', 1);
is_deeply $result, {'' => 'foo'}, 'right structure';
is $pattern->render($result,       1), '/foo', 'right result';
is $pattern->render({'' => 'bar'}, 1), '/bar', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/#');
$result  = $pattern->match('/foo.bar', 1);
is_deeply $result, {'' => 'foo.bar'}, 'right structure';
is $pattern->render($result,           1), '/foo.bar', 'right result';
is $pattern->render({'' => 'bar.baz'}, 1), '/bar.baz', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/*');
$result  = $pattern->match('/foo/bar', 1);
is_deeply $result, {'' => 'foo/bar'}, 'right structure';
is $pattern->render($result,           1), '/foo/bar', 'right result';
is $pattern->render({'' => 'bar/baz'}, 1), '/bar/baz', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/:/:0');
$result  = $pattern->match('/foo/bar', 1);
is_deeply $result, {'' => 'foo', '0' => 'bar'}, 'right structure';
is $pattern->render($result,                     1), '/foo/bar', 'right result';
is $pattern->render({'' => 'bar', '0' => 'baz'}, 1), '/bar/baz', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/<:>test/<0>');
$result  = $pattern->match('/footest/bar', 1);
is_deeply $result, {'' => 'foo', '0' => 'bar'}, 'right structure';
is $pattern->render($result, 1), '/footest/bar', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('/<>test');
$result  = $pattern->match('/footest', 1);
is_deeply $result, {'' => 'foo'}, 'right structure';
is $pattern->render($result, 1), '/footest', 'right result';

# Normalize slashes
$pattern = Mojolicious::Routes::Pattern->new(':foo/');
$result  = $pattern->match('/bar', 1);
is_deeply $result, {'foo' => 'bar'}, 'right structure';
is $pattern->render($result, 1), '/bar', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('//:foo//bar//');
$result  = $pattern->match('/foo/bar', 1);
is_deeply $result, {'foo' => 'foo'}, 'right structure';
is $pattern->render($result, 1), '/foo/bar', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('//');
$result  = $pattern->match('/', 1);
is_deeply $result, {}, 'right structure';
is $pattern->render($result, 1), '', 'right result';
$pattern = Mojolicious::Routes::Pattern->new('0');
$result  = $pattern->match('/0', 1);
is_deeply $result, {}, 'right structure';
is $pattern->render($result, 1), '/0', 'right result';

# Optional format with constraint
$pattern                        = Mojolicious::Routes::Pattern->new('/');
$pattern->defaults->{format}    = 'txt';
$pattern->constraints->{format} = ['txt'];
$result                         = $pattern->match('/', 1);
is_deeply $result, {format => 'txt'}, 'right structure';

# Unicode
$pattern = Mojolicious::Routes::Pattern->new('/<one>♥<two>');
$result  = $pattern->match('/i♥mojolicious');
is_deeply $result, {one => 'i', two => 'mojolicious'}, 'right structure';
is $pattern->render($result, 1), '/i♥mojolicious', 'right result';

# Pattern reuse
$pattern = Mojolicious::Routes::Pattern->new->parse('/first')->parse('/second')->defaults({test => 'works'});
ok !$pattern->match('/first'), 'no result';
$result = $pattern->match('/second');
is_deeply $result, {test => 'works'}, 'right structure';
is $pattern->render($result, 1), '/second', 'right result';

# Placeholder types
$pattern = Mojolicious::Routes::Pattern->new->types({num => qr/\d+/})->parse('/foo/<bar:num>/baz');
$result  = $pattern->match('/foo/23/baz', 1);
is_deeply $result, {'bar' => 23}, 'right structure';
is $pattern->render($result, 1), '/foo/23/baz', 'right result';
ok !$pattern->match('/foo/bar/baz', 1), 'no result';

subtest 'Successive placeholders' => sub {
  subtest 'Format' => sub {
    my $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-<c>', format => ['html']);
    is_deeply $pattern->match('/1-2-3-4.html', 1), {a => '1-2', b => 3, c => 4,   format => 'html'}, 'right structure';
    is_deeply $pattern->match('/-----.html',   1), {a => '-', b => '-', c => '-', format => 'html'}, 'right structure';
    ok !$pattern->match('/1-2.html',     1), 'no result';
    ok !$pattern->match('/1-2-3/4.html', 1), 'no result';
  };

  subtest 'More text' => sub {
    my $pattern = Mojolicious::Routes::Pattern->new('/foo-<a>-<b>-bar/<c><d>.baz');
    is_deeply $pattern->match('/foo-1-bar-2-bar/345.baz'), {a => '1-bar', b => 2, c => 34, d => 5}, 'right structure';
    ok !$pattern->match('/foo-1-2/34.baz'), 'no result';
    $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-<c>-edit');
    is_deeply $pattern->match('/1-2-3-4-edit'),    {a => '1-2',    b => 3,   c => 4},   'right structure';
    is_deeply $pattern->match('/1-edit-2-3-edit'), {a => '1-edit', b => 2,   c => 3},   'right structure';
    is_deeply $pattern->match('/-------edit'),     {a => '--',     b => '-', c => '-'}, 'right structure';
    ok !$pattern->match('/1-2-edit'),            'no result';
    ok !$pattern->match('/1-edit-2-3'),          'no result';
    ok !$pattern->match('/1-2-3-edit-4'),        'no result';
    ok !$pattern->match('/1-edit' . '-' x 2000), 'no result';
  };

  subtest 'Other placeholder types' => sub {
    my $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b><#c>');
    is_deeply $pattern->match('/1-2-34'), {a => '1-2', b => 3, c => 4}, 'right structure';
    $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b><c>', c => qr/\d+/);
    is_deeply $pattern->match('/1-2-34'), {a => '1-2', b => 3, c => 4}, 'right structure';
    $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-<c>-<d>', d => qr/\d+/);
    is_deeply $pattern->match('/1-2-3-4-5'), {a => '1-2', b => 3, c => 4,    d => 5}, 'right structure';
    is_deeply $pattern->match('/1-2-3--5'),  {a => 1,     b => 2, c => '3-', d => 5}, 'right structure';
    ok !$pattern->match('/1-2-3-4-x'),     'no result';
    ok !$pattern->match('/' . '-' x 2000), 'no result';
    $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-<c>-<d>/<e>', d => [qw(foo bar)]);
    is_deeply $pattern->match('/1-2-3-4-bar/5'), {a => '1-2', b => 3, c => 4, d => 'bar', e => 5}, 'right structure';
    ok !$pattern->match('/' . '-bar' x 500 . '/'), 'no result';
  };

  subtest 'Constraint with more than one possible match' => sub {
    my $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b><c>', c => [qw(b bbc)], format => ['html']);
    is_deeply $pattern->match('/1-2bbc.html', 1), {a => 1, b => 2, c => 'bbc', format => 'html'}, 'right structure';
    ok !$pattern->match('/1-2bbc.txt', 1), 'no result';
    $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-<c>', c => qr/[^.]+/, format => ['html', 'json']);
    is_deeply $pattern->match('/1-2-3-4.json', 1), {a => '1-2', b => 3, c => 4, format => 'json'}, 'right structure';
    ok !$pattern->match('/' . '-' x 2000 . '.txt', 1), 'no result';
  };

  subtest 'Constraint with capture group' => sub {
    my $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-<c>', c => qr/(\d)\d*/);
    is $pattern->match('/1-2-34')->{c}, 34, 'right value';
  };

  subtest 'Optional placeholder' => sub {
    my $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>')->defaults({b => 'test'});
    is_deeply $pattern->match('/1-2-3', 1), {a => '1-2', b => 3},      'right structure';
    is_deeply $pattern->match('/1-2-',  1), {a => '1-2', b => 'test'}, 'right structure';
    $pattern = Mojolicious::Routes::Pattern->new('/<a>-<b>-edit')->defaults({b => 'test'});
    is_deeply $pattern->match('/1-2-edit'), {a => 1, b => 2},      'right structure';
    is_deeply $pattern->match('/1--edit'),  {a => 1, b => 'test'}, 'right structure';
    ok !$pattern->match('/1-edit'), 'no result';
  };
};

subtest 'Alternate placeholder characters' => sub {
  my $pattern = Mojolicious::Routes::Pattern->new->placeholder_start('|')->parse('/|test');
  my $result  = $pattern->match('/foo');
  is_deeply $result, {test => 'foo'}, 'right structure';
  is $pattern->render($result, 1), '/foo', 'right result';
  $pattern = Mojolicious::Routes::Pattern->new->relaxed_start('|')->parse('/|test');
  $result  = $pattern->match('/foo');
  is_deeply $result, {test => 'foo'}, 'right structure';
  is $pattern->render($result, 1), '/foo', 'right result';
  $pattern = Mojolicious::Routes::Pattern->new->wildcard_start('|')->parse('/|test');
  $result  = $pattern->match('/foo');
  is_deeply $result, {test => 'foo'}, 'right structure';
  is $pattern->render($result, 1), '/foo', 'right result';
  $pattern = Mojolicious::Routes::Pattern->new->types({num => qr/\d+/})->type_start('|')->parse('/<test|num>');
  $result  = $pattern->match('/42');
  is_deeply $result, {test => '42'}, 'right structure';
  is $pattern->render($result, 1), '/42', 'right result';
};

subtest 'Escaped characters' => sub {
  my $pattern = Mojolicious::Routes::Pattern->new('/:foo/#bar/*baz');
  is $pattern->render({foo => '../a', bar => 'b/%2F', baz => 'c/d%2Fe'}), '/..%2Fa/b%2F%252F/c/d%252Fe', 'right result';
};

done_testing();
