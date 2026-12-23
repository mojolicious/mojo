package Mojo::DOM::CSS;
use Mojo::Base -base;

use Carp       qw(croak);
use Mojo::Util qw(dumper trim);

use constant DEBUG => $ENV{MOJO_DOM_CSS_DEBUG} || 0;

has 'tree';

# Sibling positions and the results of combinators, collected once for the duration of a selection, so selectors like
# "p + p", ":nth-child()", ":not(div p)" or ":has(p)" do not have to collect them again for every element (which would
# be quadratic)
our $CACHE;

my $ESCAPE_RE = qr/\\[^0-9a-fA-F]|\\[0-9a-fA-F]{1,6}/;
my $ATTR_RE   = qr/
  \[
  ((?:$ESCAPE_RE|[\w\-])+)                              # Key
  (?:
    (\W)?=                                              # Operator
    (?:"((?:\\"|[^"])*)"|'((?:\\'|[^'])*)'|([^\]]+?))   # Value
    (?:\s+(?:(i|I)|s|S))?                               # Case-sensitivity
  )?
  \]
/x;

sub matches {
  my $tree = shift->tree;
  return undef if $tree->[0] ne 'tag';
  local $CACHE = $CACHE // {};
  return _match(_compile(@_), $tree, $tree, _root($tree));
}

sub select     { _select(0, shift->tree, _compile(@_)) }
sub select_one { _select(1, shift->tree, _compile(@_)) }

sub _absolutize { [map { _is_scoped($_) ? $_ : [[['pc', 'scope']], ' ', @$_] } @{shift()}] }

sub _all_tags {
  my ($tree, $seen) = @_;

  my @tags;
  my @queue = @$tree[($tree->[0] eq 'root' ? 1 : 4) .. $#$tree];
  while (my $current = shift @queue) {
    next if $current->[0] ne 'tag' || $seen && $seen->{$current}++;
    push @tags, $current;
    unshift @queue, @$current[4 .. $#$current];
  }

  return \@tags;
}

sub _attr {
  my ($name, $value_re, $current) = @_;

  my $attrs = $current->[2];
  return undef unless exists $attrs->{$name};

  my $value = $attrs->{$name};
  return undef if !defined $value && defined $value_re;
  return 1     if !defined $value_re || $value =~ $value_re;

  return undef;
}

sub _compile {
  my ($css, %ns) = (trim('' . shift), @_);

  my $group = [[]];
  while (my $selectors = $group->[-1]) {
    push @$selectors, [] unless @$selectors && ref $selectors->[-1];
    my $last = $selectors->[-1];

    # Separator
    if ($css =~ /\G\s*,\s*/gc) { push @$group, [] }

    # Combinator
    elsif ($css =~ /\G\s*([>+~])\s*/gc) {
      push @$last,      ['pc', 'scope'] unless @$last;
      push @$selectors, $1;
    }

    # Descendant combinator
    elsif ($css =~ /\G\s+/gc) {
      push @$last,      ['pc', 'scope'] unless @$last;
      push @$selectors, ' ';
    }

    # Class or ID
    elsif ($css =~ /\G([.#])((?:$ESCAPE_RE\s?|[^,.#:[\s>~+])+)/gco) {
      my ($name, $op) = $1 eq '.' ? ('class', '~') : ('id', '');
      push @$last, ['attr', $name, _value($op, $2)];
    }

    # Attributes
    elsif ($css =~ /\G$ATTR_RE/gco) { push @$last, ['attr', _unescape($1), _value($2 // '', $3 // $4 // $5, $6)] }

    # Pseudo-class
    elsif ($css =~ /\G:([\w\-]+)(?:\(((?:\([^)]+\)|[^)])+)\))?/gcs) {
      my ($name, $args) = (lc $1, $2);

      # ":text" (raw text)
      $args = [$args =~ m!^/(.+)/$! ? qr/$1/ : qr/\Q$args\E/i] if $name eq 'text';

      # ":is" and ":not" (contains more selectors)
      $args = _compile($args, %ns) if $name eq 'has' || $name eq 'is' || $name eq 'not';

      # ":nth-*" (with An+B notation)
      $args = _equation($args) if $name =~ /^nth-/;

      # ":first-*", ":last-*" (rewrite to ":nth-(last-)*")
      ($name, $args) = ("nth-$+", [0, 1]) if $name =~ /^(?:first-(.+)|(last-.+))$/;

      push @$last, ['pc', $name, $args];
    }

    # Tag
    elsif ($css =~ /\G((?:$ESCAPE_RE\s|\\[\s\S]|[^,.#:[\s>~+])+)/gco) {
      my $alias = (my $name = $1) =~ s/^([^|]*)\|// && $1 ne '*' ? $1                                  : undef;
      my $ns    = length $alias                                  ? $ns{$alias} // return [['invalid']] : $alias;
      push @$last, ['tag', $name eq '*' ? undef : _name($name), _unescape($ns)];
    }

    else { pos $css < length $css ? croak "Unknown CSS selector: $css" : last }
  }

  warn qq{-- CSS Selector ($css)\n@{[dumper $group]}} if DEBUG;
  return $group;
}

sub _earliest {
  my %earliest;
  for my $node (@{shift()}) {
    next if $node->[0] eq 'root' || !$node->[3];
    my (undef, $index) = _position($node);
    my $first = $earliest{$node->[3]};
    $earliest{$node->[3]} = [$node, $index] if !$first || $index < $first->[1];
  }
  return map { $_->[0] } values %earliest;
}

sub _equation {
  return [0, 0] unless my $equation = shift;

  # "even"
  return [2, 0] if $equation =~ /^\s*even\s*$/i;

  # "odd"
  return [2, 1] if $equation =~ /^\s*odd\s*$/i;

  # "4", "+4" or "-4"
  return [0, $1] if $equation =~ /^\s*((?:\+|-)?\d+)\s*$/;

  # "n", "4n", "+4n", "-4n", "n+1", "4n-1", "+4n-1" (and other variations)
  return [0, 0] unless $equation =~ /^\s*((?:\+|-)?(?:\d+)?)?n\s*((?:\+|-)\s*\d+)?\s*$/i;
  return [$1 eq '-' ? -1 : !length $1 ? 1 : $1, join('', split(' ', $2 // 0))];
}

sub _evaluate {
  my ($group, $tree, $scope, $pool) = @_;

  my (@results, %seen);
  push @results, grep { !$seen{$_}++ } _evaluate_one($_, $tree, $scope, $pool) for @$group;

  return \@results;
}

sub _evaluate_one {
  my ($selector, $tree, $scope, $pool) = @_;

  # Match the leftmost compound, then propagate forward through combinators
  my @parts    = @$selector;
  my $compound = shift @parts;
  return () unless ref $compound;
  my @candidates = grep { _selector($compound, $_, $tree, $scope) } @$pool;

  while (@parts) {
    my $combinator = shift @parts;
    my $next       = shift @parts;
    return () unless ref $next;

    # The following siblings of a node include those of all later siblings, so for "~" only the earliest node of
    # every parent needs to be expanded, otherwise "p ~ p" would be quadratic
    my (%seen, @new);
    for my $node ($combinator eq '~' ? _earliest(\@candidates) : @candidates) {
      push @new, grep { _selector($next, $_, $tree, $scope) } _step_forward($combinator, $node, \%seen);
    }
    @candidates = @new;
  }

  return @candidates;
}

sub _filter {
  my ($self, $nodes) = (shift, shift);
  return $nodes unless @$nodes;

  local $CACHE = {};
  my ($group, $root) = (_compile(@_), _root($nodes->[0]));
  return [grep { $_->[0] eq 'tag' && _match($group, $_, $_, $root) } @$nodes];
}

sub _has {
  my ($group, $current, $tree, $scope) = @_;

  # Selectors can start with ":scope", but if it is used anywhere else the whole tree has to be searched
  my $scoped = $CACHE->{"$group:scoped"} //= grep { _is_scoped($_) && !_is_relative($_) } @$group;
  return _select(1, $current, $group) if $scoped;

  # Relative selectors continue after ":scope"
  my $start = $CACHE->{"$group:start"} //= [map { _is_relative($_) ? 2 : 0 } @$group];
  _has_one($group->[$_], $current, $tree, $scope, $start->[$_]) and return 1 for 0 .. $#$group;
  return undef;
}

sub _has_match {
  my ($selector, $current, $tree, $scope, $i) = @_;
  no warnings 'recursion';
  return _selector($selector->[$i], $current, $tree, $scope)
    && ($i == $#$selector || _has_one($selector, $current, $tree, $scope, $i + 2));
}

sub _has_one {
  my ($selector, $current, $tree, $scope, $i) = @_;

  # Propagate forward through combinators until every compound has matched at least one node
  return undef unless ref $selector->[$i];
  my $combinator = $i ? $selector->[$i - 1] : ' ';

  # " " (descendants)
  if ($combinator eq ' ') {
    my $cache = $CACHE->{"$selector:$i:has"} //= {};
    return $cache->{$current} if defined $cache->{$current};

    no warnings 'recursion';
    for my $node (@$current[($current->[0] eq 'root' ? 1 : 4) .. $#$current]) {
      next unless $node->[0] eq 'tag';
      return $cache->{$current} = 1
        if _has_match($selector, $node, $tree, $scope, $i) || _has_one($selector, $node, $tree, $scope, $i);
    }
    return $cache->{$current} = 0;
  }

  # ">" (children only)
  if ($combinator eq '>') {
    _has_match($selector, $_, $tree, $scope, $i) and return 1 for _step_forward('>', $current);
    return undef;
  }

  # "+" (immediately following)
  return undef if $current->[0] eq 'root';
  my ($siblings, $index) = _position($current);
  return $index < $#$siblings && _has_match($selector, $siblings->[$index + 1], $tree, $scope, $i)
    if $combinator eq '+';

  # "~" (following siblings, only the last match matters)
  my $last = $CACHE->{"$selector:$i:has:$siblings"} //= {next => $#$siblings};
  while (!defined $last->{match} && $last->{next} > $index) {
    my $next = $last->{next}--;
    $last->{match} = $next if _has_match($selector, $siblings->[$next], $tree, $scope, $i);
  }
  return defined $last->{match} && $last->{match} > $index;
}

sub _is_relative {
  my ($first, @rest) = @{shift()};

  # Selector that starts with ":scope", but does not use it anywhere else
  return undef unless @rest && ref $first && @$first == 1 && $first->[0][0] eq 'pc' && $first->[0][1] eq 'scope';
  return !_is_scoped(\@rest);
}

sub _is_scoped {
  my $selector = shift;

  for my $pc (grep { $_->[0] eq 'pc' } map { ref $_ ? @$_ : () } @$selector) {

    # Selector with ":scope"
    return 1 if $pc->[1] eq 'scope';

    # Argument of functional pseudo-class with ":scope" (":has" has its own scope)
    return 1 if ($pc->[1] eq 'is' || $pc->[1] eq 'not') && grep { _is_scoped($_) } @{$pc->[2]};
  }

  return undef;
}

sub _match {
  my ($group, $current, $tree, $scope) = @_;
  _match_one($_, $current, $tree, $scope) and return 1 for @$group;
  return undef;
}

sub _match_one {
  my ($selector, $current, $tree, $scope, $i) = @_;

  # Match the rightmost compound, then propagate backward through combinators
  $i //= $#$selector;
  return undef unless ref $selector->[$i] && _selector($selector->[$i], $current, $tree, $scope);
  return 1     if $i == 0;
  return undef if $current->[0] eq 'root';
  my $combinator = $selector->[$i - 1];
  $i -= 2;

  # ">" (parent only)
  return $current->[3] && _match_parent($selector, $current->[3], $tree, $scope, $i) if $combinator eq '>';

  # " " (ancestors, the result is the same for all nodes on the way up to the closest match)
  if ($combinator eq ' ') {
    my $cache = $CACHE->{"$selector:$i:$scope"} //= {};
    return $cache->{$current} if defined $cache->{$current};

    my ($result, @nodes);
    until (defined $result) {
      push @nodes, $current;
      my $parent = $current->[0] eq 'root' ? undef : $current->[3];
      if    (!$parent)                                             { $result = 0 }
      elsif (_match_parent($selector, $parent, $tree, $scope, $i)) { $result = 1 }
      else                                                         { $result = $cache->{$current = $parent} }
    }
    @$cache{@nodes} = ($result) x @nodes;
    return $result;
  }

  # "+" (immediately preceding)
  my ($siblings, $index) = _position($current);
  return $index && _match_one($selector, $siblings->[$index - 1], $tree, $scope, $i) if $combinator eq '+';

  # "~" (preceding siblings, only the first match matters)
  my $first = $CACHE->{"$selector:$i:$scope:$siblings"} //= {next => 0};
  while (!defined $first->{match} && $first->{next} < $index) {
    my $next = $first->{next}++;
    $first->{match} = $next if _match_one($selector, $siblings->[$next], $tree, $scope, $i);
  }
  return defined $first->{match} && $first->{match} < $index;
}

sub _match_parent {
  my ($selector, $current, $tree, $scope, $i) = @_;

  # Only once for all children
  my $cache = $CACHE->{"$selector:$i:$scope:parent"} //= {};
  return $cache->{$current} //= _match_one($selector, $current, $tree, $scope, $i) ? 1 : 0;
}

sub _name {qr/(?:^|:)\Q@{[_unescape(shift)]}\E$/}

sub _namespace {
  my ($ns, $current) = @_;

  my $attr = $current->[1] =~ /^([^:]+):/ ? "xmlns:$1" : 'xmlns';
  while ($current) {
    last                               if $current->[0] eq 'root';
    return $current->[2]{$attr} eq $ns if exists $current->[2]{$attr};

    $current = $current->[3];
  }

  # Failing to match yields true if searching for no namespace, false otherwise
  return !length $ns;
}

sub _pc {
  my ($class, $args, $current, $tree, $scope) = @_;

  # ":scope" (root can only be a :scope)
  return $current eq $scope if $class eq 'scope';
  return undef              if $current->[0] eq 'root';

  # ":checked"
  return exists $current->[2]{checked} || exists $current->[2]{selected} if $class eq 'checked';

  # ":not"
  return !_match($args, $current, $current, $scope) if $class eq 'not';

  # ":is"
  return !!_match($args, $current, $current, $scope) if $class eq 'is';

  # ":has"
  return !!_has($args, $current, $tree, $scope) if $class eq 'has';

  # ":empty"
  return !grep { !($_->[0] eq 'comment' || $_->[0] eq 'pi') } @$current[4 .. $#$current] if $class eq 'empty';

  # ":root"
  return $current->[3] && $current->[3][0] eq 'root' if $class eq 'root';

  # ":text"
  return grep { ($_->[0] eq 'text' || $_->[0] eq 'raw') && $_->[1] =~ $args->[0] } @$current[4 .. $#$current]
    if $class eq 'text';

  # ":any-link", ":link" and ":visited"
  if ($class eq 'any-link' || $class eq 'link' || $class eq 'visited') {
    return undef unless $current->[0] eq 'tag' && exists $current->[2]{href};
    return !!grep { $current->[1] eq $_ } qw(a area link);
  }

  # ":only-child" or ":only-of-type"
  if ($class eq 'only-child' || $class eq 'only-of-type') {
    my ($siblings) = _position($current, $class eq 'only-of-type' ? $current->[1] : undef);
    return @$siblings == 1;
  }

  # ":nth-child", ":nth-last-child", ":nth-of-type" or ":nth-last-of-type"
  if (ref $args) {
    my $type = $class eq 'nth-of-type' || $class eq 'nth-last-of-type' ? $current->[1] : undef;
    my ($siblings, $index) = _position($current, $type);
    $index = $#$siblings - $index if $class eq 'nth-last-child' || $class eq 'nth-last-of-type';
    $index++;

    my $delta = $index - $args->[1];
    return 1 if $delta == 0;
    return $args->[0] != 0 && ($delta < 0) == ($args->[0] < 0) && $delta % $args->[0] == 0;
  }

  # Everything else
  return undef;
}

sub _position {
  my ($current, $type) = @_;

  # Generated tags have no parent
  return ([$current], 0) unless my $parent = $current->[3];

  # Siblings are grouped by type in one pass, so many different types do not have to be collected one by one
  my $groups = $CACHE->{$parent . (defined $type ? ':type' : '')} //= do {
    my %groups;
    for my $tag (grep { $_->[0] eq 'tag' } @$parent[($parent->[0] eq 'root' ? 1 : 4) .. $#$parent]) {
      my $group = $groups{defined $type ? $tag->[1] : ''} //= [[], {}];
      push @{$group->[0]}, $tag;
      $group->[1]{$tag} = $#{$group->[0]};
    }
    \%groups;
  };
  my $group = $groups->{$type // ''};

  return ($group->[0], $group->[1]{$current});
}

sub _root {
  my $tree = shift;
  $tree = $tree->[3] while $tree->[0] ne 'root';
  return $tree;
}

sub _select {
  my ($one, $scope, $group) = @_;
  local $CACHE = $CACHE // {};

  # Scoped selectors require the whole tree to be searched, unless they are relative to the scope
  my $tree = $scope;
  if (grep { _is_scoped($_) } @$group) {
    $group = _absolutize($group);
    if (grep { !_is_relative($_) } @$group) {
      $tree = _root($scope);
    }
    elsif ($scope->[0] eq 'tag' && grep { $_->[1] =~ /^[+~]$/ } @$group) {
      $tree = $scope->[3] // $scope;
    }
  }

  # Without combinators the first match in document order can be returned right away
  if ($one && !grep { @$_ != 1 || !ref $_->[0] } @$group) {
    my @queue = @$tree[($tree->[0] eq 'root' ? 1 : 4) .. $#$tree];
    while (my $current = shift @queue) {
      next unless $current->[0] eq 'tag';
      return $current if grep { _selector($_->[0], $current, $tree, $scope) } @$group;
      unshift @queue, @$current[4 .. $#$current];
    }
    return undef;
  }

  # Pool includes $tree so ":scope" can match it, but results exclude it
  my $tags  = _all_tags($tree);
  my %match = map { $_ => 1 } @{_evaluate($group, $tree, $scope, [$tree, @$tags])};

  my @results;
  for my $node (@$tags) {
    next unless $match{$node};
    return $node if $one;
    push @results, $node;
  }

  return $one ? undef : \@results;
}

sub _selector {
  my ($selector, $current, $tree, $scope) = @_;

  # The root might be the scope
  my $is_tag = $current->[0] eq 'tag';
  for my $s (@$selector) {
    my $type = $s->[0];

    # Tag
    if ($is_tag && $type eq 'tag') {
      return undef if defined $s->[1] && $current->[1] !~ $s->[1];
      return undef if defined $s->[2] && !_namespace($s->[2], $current);
    }

    # Attribute
    elsif ($is_tag && $type eq 'attr') { return undef unless _attr(@$s[1, 2], $current) }

    # Pseudo-class
    elsif ($type eq 'pc') { return undef unless _pc(@$s[1, 2], $current, $tree, $scope) }

    # No match
    else { return undef }
  }

  return 1;
}

sub _step_forward {
  my ($combinator, $node, $seen) = @_;

  # " " (descendants, only once for nested nodes)
  return @{_all_tags($node, $seen)} if $combinator eq ' ';

  # ">" (children only)
  return grep { $_->[0] eq 'tag' } @$node[($node->[0] eq 'root' ? 1 : 4) .. $#$node] if $combinator eq '>';

  # "~" (following siblings) and "+" (immediately following)
  return () if $node->[0] eq 'root';
  my ($siblings, $index) = _position($node);
  return $combinator eq '+' ? ($siblings->[$index + 1] // ()) : @$siblings[$index + 1 .. $#$siblings];
}

sub _unescape {
  return undef unless defined(my $value = shift);

  # Remove escaped newlines
  $value =~ s/\\\n//g;

  # Unescape Unicode characters
  $value =~ s/\\([0-9a-fA-F]{1,6})\s?/pack 'U', hex $1/ge;

  # Remove backslash
  $value =~ s/\\//g;

  return $value;
}

sub _value {
  my ($op, $value, $insensitive) = @_;
  return undef unless defined $value;
  $value = ($insensitive ? '(?i)' : '') . quotemeta _unescape($value);

  # "~=" (word)
  return qr/(?:^|\s)$value(?:\s|$)/ if $op eq '~';

  # "|=" (hyphen-separated)
  return qr/^$value(?:-|$)/ if $op eq '|';

  # "*=" (contains)
  return qr/$value/ if $op eq '*';

  # "^=" (begins with)
  return qr/^$value/ if $op eq '^';

  # "$=" (ends with)
  return qr/$value$/ if $op eq '$';

  # Everything else
  return qr/^$value$/;
}

1;

=encoding utf8

=head1 NAME

Mojo::DOM::CSS - CSS selector engine

=head1 SYNOPSIS

  use Mojo::DOM::CSS;

  # Select elements from DOM tree
  my $css = Mojo::DOM::CSS->new(tree => $tree);
  my $elements = $css->select('h1, h2, h3');

=head1 DESCRIPTION

L<Mojo::DOM::CSS> is the CSS selector engine used by L<Mojo::DOM>, based on the L<HTML Living
Standard|https://html.spec.whatwg.org> and L<Selectors Level 3|https://www.w3.org/TR/css3-selectors/>.

=head1 SELECTORS

All CSS selectors that make sense for a standalone parser are supported.

=head2 *

Any element.

  my $all = $css->select('*');

=head2 E

An element of type C<E>.

  my $title = $css->select('title');

=head2 E[foo]

An C<E> element with a C<foo> attribute.

  my $links = $css->select('a[href]');

=head2 E[foo="bar"]

An C<E> element whose C<foo> attribute value is exactly equal to C<bar>.

  my $case_sensitive = $css->select('input[type="hidden"]');
  my $case_sensitive = $css->select('input[type=hidden]');

=head2 E[foo="bar" i]

An C<E> element whose C<foo> attribute value is exactly equal to any (ASCII-range) case-permutation of C<bar>. Note
that this selector is B<EXPERIMENTAL> and might change without warning!

  my $case_insensitive = $css->select('input[type="hidden" i]');
  my $case_insensitive = $css->select('input[type=hidden i]');
  my $case_insensitive = $css->select('input[class~="foo" i]');

This selector is part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is still a work in progress.

=head2 E[foo="bar" s]

An C<E> element whose C<foo> attribute value is exactly and case-sensitively equal to C<bar>. Note that this selector
is B<EXPERIMENTAL> and might change without warning!

  my $case_sensitive = $css->select('input[type="hidden" s]');

This selector is part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is still a work in progress.

=head2 E[foo~="bar"]

An C<E> element whose C<foo> attribute value is a list of whitespace-separated values, one of which is exactly equal to
C<bar>.

  my $foo = $css->select('input[class~="foo"]');
  my $foo = $css->select('input[class~=foo]');

=head2 E[foo^="bar"]

An C<E> element whose C<foo> attribute value begins exactly with the string C<bar>.

  my $begins_with = $css->select('input[name^="f"]');
  my $begins_with = $css->select('input[name^=f]');

=head2 E[foo$="bar"]

An C<E> element whose C<foo> attribute value ends exactly with the string C<bar>.

  my $ends_with = $css->select('input[name$="o"]');
  my $ends_with = $css->select('input[name$=o]');

=head2 E[foo*="bar"]

An C<E> element whose C<foo> attribute value contains the substring C<bar>.

  my $contains = $css->select('input[name*="fo"]');
  my $contains = $css->select('input[name*=fo]');

=head2 E[foo|="en"]

An C<E> element whose C<foo> attribute has a hyphen-separated list of values beginning (from the left) with C<en>.

  my $english = $css->select('link[hreflang|=en]');

=head2 E:root

An C<E> element, root of the document.

  my $root = $css->select(':root');

=head2 E:nth-child(n)

An C<E> element, the C<n-th> child of its parent.

  my $third = $css->select('div:nth-child(3)');
  my $odd   = $css->select('div:nth-child(odd)');
  my $even  = $css->select('div:nth-child(even)');
  my $top3  = $css->select('div:nth-child(-n+3)');

=head2 E:nth-last-child(n)

An C<E> element, the C<n-th> child of its parent, counting from the last one.

  my $third    = $css->select('div:nth-last-child(3)');
  my $odd      = $css->select('div:nth-last-child(odd)');
  my $even     = $css->select('div:nth-last-child(even)');
  my $bottom3  = $css->select('div:nth-last-child(-n+3)');

=head2 E:nth-of-type(n)

An C<E> element, the C<n-th> sibling of its type.

  my $third = $css->select('div:nth-of-type(3)');
  my $odd   = $css->select('div:nth-of-type(odd)');
  my $even  = $css->select('div:nth-of-type(even)');
  my $top3  = $css->select('div:nth-of-type(-n+3)');

=head2 E:nth-last-of-type(n)

An C<E> element, the C<n-th> sibling of its type, counting from the last one.

  my $third    = $css->select('div:nth-last-of-type(3)');
  my $odd      = $css->select('div:nth-last-of-type(odd)');
  my $even     = $css->select('div:nth-last-of-type(even)');
  my $bottom3  = $css->select('div:nth-last-of-type(-n+3)');

=head2 E:first-child

An C<E> element, first child of its parent.

  my $first = $css->select('div p:first-child');

=head2 E:last-child

An C<E> element, last child of its parent.

  my $last = $css->select('div p:last-child');

=head2 E:first-of-type

An C<E> element, first sibling of its type.

  my $first = $css->select('div p:first-of-type');

=head2 E:last-of-type

An C<E> element, last sibling of its type.

  my $last = $css->select('div p:last-of-type');

=head2 E:only-child

An C<E> element, only child of its parent.

  my $lonely = $css->select('div p:only-child');

=head2 E:only-of-type

An C<E> element, only sibling of its type.

  my $lonely = $css->select('div p:only-of-type');

=head2 E:empty

An C<E> element that has no children (including text nodes).

  my $empty = $css->select(':empty');

=head2 E:any-link

Alias for L</"E:link">. Note that this selector is B<EXPERIMENTAL> and might change without warning! This selector is
part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is still a work in progress.

=head2 E:link

An C<E> element being the source anchor of a hyperlink of which the target is not yet visited (C<:link>) or already
visited (C<:visited>). Note that L<Mojo::DOM::CSS> is not stateful, therefore C<:any-link>, C<:link> and C<:visited>
yield exactly the same results.

  my $links = $css->select(':any-link');
  my $links = $css->select(':link');
  my $links = $css->select(':visited');

=head2 E:visited

Alias for L</"E:link">.

=head2 E:scope

An C<E> element being a designated reference element. Note that this selector is B<EXPERIMENTAL> and might change
without warning!

  my $scoped = $css->select('a:not(:scope > a)');
  my $scoped = $css->select('div :scope p');
  my $scoped = $css->select('~ p');

This selector is part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is still a work in progress.

=head2 E:checked

A user interface element C<E> which is checked (for instance a radio-button or checkbox).

  my $input = $css->select(':checked');

=head2 E.warning

An C<E> element whose class is "warning".

  my $warning = $css->select('div.warning');

=head2 E#myid

An C<E> element with C<ID> equal to "myid".

  my $foo = $css->select('div#foo');

=head2 E:not(s1, s2)

An C<E> element that does not match either compound selector C<s1> or compound selector C<s2>. Note that support for
compound selectors is B<EXPERIMENTAL> and might change without warning!

  my $others = $css->select('div p:not(:first-child, :last-child)');

Support for compound selectors was added as part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is
still a work in progress.

=head2 E:is(s1, s2)

An C<E> element that matches compound selector C<s1> and/or compound selector C<s2>. Note that this selector is
B<EXPERIMENTAL> and might change without warning!

  my $headers = $css->select(':is(section, article, aside, nav) h1');

This selector is part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is still a work in progress.

=head2 E:has(rs1, rs2)

An C<E> element, if either of the relative selectors C<rs1> or C<rs2>, when evaluated with C<E> as the :scope elements,
match an element. Note that this selector is B<EXPERIMENTAL> and might change without warning!

  my $link = $css->select('a:has(> img)');

This selector is part of L<Selectors Level 4|https://dev.w3.org/csswg/selectors-4>, which is still a work in progress.
Also be aware that this feature is currently marked C<at-risk>, so there is a high chance that it will get removed
completely.

=head2 E:text(string_or_regex)

An C<E> element containing text content that substring matches C<string_or_regex> case-insensitively or that regex
matches C<string_or_regex>. For regular expressions use the format C<:text(/.../)>. Note that this selector is
B<EXPERIMENTAL> and might change without warning!

  # Substring match
  my $login = $css->select(':text(Log in)');

  # Regex match
  my $login = $css->select(':text(/Log ?in/)');

  # Regex match (case-insensitive)
  my $login = $css->select(':text(/(?i:Log ?in)/)');

This is a custom selector for L<Mojo::DOM> and not part of any spec.

=head2 A|E

An C<E> element that belongs to the namespace alias C<A> from L<CSS Namespaces Module Level
3|https://www.w3.org/TR/css-namespaces-3/>. Key/value pairs passed to selector methods are used to declare namespace
aliases.

  my $elem = $css->select('lq|elem', lq => 'http://example.com/q-markup');

Using an empty alias searches for an element that belongs to no namespace.

  my $div = $c->select('|div');

=head2 E F

An C<F> element descendant of an C<E> element.

  my $headlines = $css->select('div h1');

=head2 E E<gt> F

An C<F> element child of an C<E> element.

  my $headlines = $css->select('html > body > div > h1');

=head2 E + F

An C<F> element immediately preceded by an C<E> element.

  my $second = $css->select('h1 + h2');

=head2 E ~ F

An C<F> element preceded by an C<E> element.

  my $second = $css->select('h1 ~ h2');

=head2 E, F, G

Elements of type C<E>, C<F> and C<G>.

  my $headlines = $css->select('h1, h2, h3');

=head2 E[foo=bar][bar=baz]

An C<E> element whose attributes match all following attribute selectors.

  my $links = $css->select('a[foo^=b][foo$=ar]');

=head1 ATTRIBUTES

L<Mojo::DOM::CSS> implements the following attributes.

=head2 tree

  my $tree = $css->tree;
  $css     = $css->tree(['root']);

Document Object Model. Note that this structure should only be used very carefully since it is very dynamic.

=head1 METHODS

L<Mojo::DOM::CSS> inherits all methods from L<Mojo::Base> and implements the following new ones.

=head2 matches

  my $bool = $css->matches('head > title');
  my $bool = $css->matches('svg|line', svg => 'http://www.w3.org/2000/svg');

Check if first node in L</"tree"> matches the CSS selector. Trailing key/value pairs can be used to declare xml
namespace aliases.

=head2 select

  my $results = $css->select('head > title');
  my $results = $css->select('svg|line', svg => 'http://www.w3.org/2000/svg');

Run CSS selector against L</"tree">. Trailing key/value pairs can be used to declare xml namespace aliases.

=head2 select_one

  my $result = $css->select_one('head > title');
  my $result =
    $css->select_one('svg|line', svg => 'http://www.w3.org/2000/svg');

Run CSS selector against L</"tree"> and stop as soon as the first node matched. Trailing key/value pairs can be used to
declare xml namespace aliases.

=head1 DEBUGGING

You can set the C<MOJO_DOM_CSS_DEBUG> environment variable to get some advanced diagnostics information printed to
C<STDERR>.

  MOJO_DOM_CSS_DEBUG=1

=head1 SEE ALSO

L<Mojolicious>, L<Mojolicious::Guides>, L<https://mojolicious.org>.

=cut
