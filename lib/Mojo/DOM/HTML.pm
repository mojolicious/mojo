package Mojo::DOM::HTML;
use Mojo::Base -base;

use Exporter     qw(import);
use Mojo::Util   qw(html_attr_unescape html_unescape xml_escape);
use Scalar::Util qw(refaddr weaken);

our @EXPORT_OK = ('tag_to_html');

has tree => sub { ['root'] };
has 'xml';

my $ATTR_RE = qr/
  ([^<>=\s\/0-9.\-][^<>=\s\/]*|\/)     # Key
  (?:
    \s*=\s*
    (?s:(["'])(.*?)\g{-2}|([^>\s]*))   # Value
  )?
  \s*
/x;
my %MARKUP = (
  doctype => qr/
    \G<!DOCTYPE(
    \s+\w+                                              # Doctype
    (?:(?:\s+\w+)?(?:\s+(?:"[^"]*"|'[^']*'))+)?         # External ID
    (?:\s+\[(?:[^<\]]++|<(?!!DOCTYPE)|\](?!\s*>))*\])?   # Int Subset
    \s*)>
  /xis,
  comment => qr/\G<!--(.*?)(?:--!?|(?<=<!--)-?(?=>))>/s,
  cdata   => qr/\G<!\[CDATA\[(.*?)\]\]>/is,
  pi      => qr/\G<\?(.*?)\?>/s,

  # DOCTYPE, CDATA (outside of foreign content) and processing instructions end at the first ">" in HTML
  html_doctype => qr/\G<!DOCTYPE([^>]*)>/i,
  html_cdata   => qr/\G<!\[CDATA\[([^>]*?)(?:\]\])?>/i,
  html_pi      => qr/\G<\?([^>]*?)\??>/
);
my $TAG_RE = qr/<(\/\s*)?([^<>\s\/0-9.\-][^<>\s\/]*)\s*/;

# HTML elements that only contain raw text
my %RAW = map { $_ => 1 } qw(iframe noembed noframes script style xmp);

# HTML elements that only contain raw text and entities
my %RCDATA = map { $_ => 1 } qw(title textarea);

# HTML elements with optional end tags
my %END = (body => 'head', optgroup => 'optgroup', option => 'option');

# HTML elements that break paragraphs
map { $END{$_} = 'p' } (
  qw(address article aside blockquote details dialog div dl fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6),
  qw(header hgroup hr main menu nav ol p pre section table ul)
);

# Container HTML elements that create their own scope
my %SCOPE = map { $_ => 1 } qw(math svg);

# SVG and MathML elements that are HTML integration points
my %INTEGRATION = map { $_ => 1 } qw(desc foreignobject mi mn mo ms mtext title);

# HTML table elements with optional end tags
my %TABLE = map { $_ => 1 } qw(colgroup tbody td tfoot th thead tr);

# HTML elements with optional end tags and scoping rules
my %CLOSE = (li => [{li => 1}, {ul => 1, ol => 1, %SCOPE}], tr => [{tr => 1}, {table => 1, %SCOPE}]);
$CLOSE{$_} = [\%TABLE, {table => 1, %SCOPE}] for qw(colgroup tbody tfoot thead);
$CLOSE{$_} = [{dd => 1, dt => 1}, {dl    => 1, %SCOPE}] for qw(dd dt);
$CLOSE{$_} = [{rp => 1, rt => 1}, {ruby  => 1, %SCOPE}] for qw(rp rt);
$CLOSE{$_} = [{th => 1, td => 1}, {table => 1, %SCOPE}] for qw(td th);

# HTML parent elements that signal no more content when closed, but that are also phrasing content
my %NO_MORE_CONTENT = (ruby => [qw(rt rp)], select => [qw(option optgroup)]);

# HTML elements without end tags
my %EMPTY = map { $_ => 1 } qw(area base br col embed hr img input keygen link menuitem meta param source track wbr);

# HTML elements categorized as phrasing content (and obsolete inline elements)
my @PHRASING = (
  qw(a abbr area audio b bdi bdo br button canvas cite code data datalist del dfn em embed i iframe img input ins kbd),
  qw(keygen label link map mark math meta meter noscript object output picture progress q ruby s samp script select),
  qw(slot small span strong sub sup svg template textarea time u var video wbr)
);
my @OBSOLETE = qw(acronym applet basefont big font strike tt);
my %PHRASING = map { $_ => 1 } @OBSOLETE, @PHRASING;

# HTML elements that don't get their self-closing flag acknowledged
my %BLOCK = map { $_ => 1 } (
  qw(a address applet article aside b big blockquote body button caption center code col colgroup dd details dialog),
  qw(dir div dl dt em fieldset figcaption figure font footer form frameset h1 h2 h3 h4 h5 h6 head header hgroup html),
  qw(i iframe li listing main marquee menu nav nobr noembed noframes noscript object ol optgroup option p plaintext),
  qw(pre rp rt s script section select small strike strong style summary table tbody td template textarea tfoot th),
  qw(thead title tr tt u ul xmp)
);

# Deeper elements are added as siblings (like in browsers), so deeply nested markup cannot make parsing quadratic
my $MAX_DEPTH = 512;

sub parse {
  my ($self, $html) = (shift, "$_[0]");

  # Detect XML from a leading declaration
  $self->xml(1) if !exists $self->{xml} && $html =~ /^\x{feff}?\s*<\?xml[\s?]/i;

  my $xml     = $self->xml;
  my $current = my $tree = ['root'];
  my (%unclosed, %depth, %tried, %unquoted);
  my $incomplete = 0;
  while ((my $offset = pos($html) // 0) < length $html) {

    # Text
    if ($html =~ /\G([^<]+)/gc) {
      _node($current, 'text', html_unescape $1);
      next;
    }

    # The rest of an unquoted attribute value in an incomplete tag is text
    if ($offset < $incomplete && (my $end = $unquoted{$offset})) {
      _node($current, 'text', html_unescape substr($html, $offset, $end - $offset));
      pos($html) = $end;
      next;
    }

    # DOCTYPE, comment, CDATA and processing instruction (only trying the regex for the opener keeps failures fast)
    my $next = substr $html, $offset + 1, 1;
    if ($next eq '!' || $next eq '?') {
      my $opener = uc substr $html, $offset, 9;
      my $type
        = substr($opener, 0, 4) eq '<!--' ? 'comment'
        : $opener eq '<!DOCTYPE'          ? 'doctype'
        : $opener eq '<![CDATA['          ? 'cdata'
        : $next eq '?'                    ? 'pi'
        :                                   undef;

      if ($type) {
        my $markup = $xml || $type eq 'comment' || $type eq 'cdata' && _foreign($current) ? $type : "html_$type";
        if (!$unclosed{$markup} && $html =~ /$MARKUP{$markup}/gc) {
          _node($current, $type, $1);
          next;
        }

        # Without an end for this one, there is none for later ones either (DOCTYPE can fail for other reasons in XML)
        $unclosed{$markup} = 1 unless $markup eq 'doctype';
      }
    }

    # Tag
    if ($html =~ /\G$TAG_RE/gco) {
      my ($is_end, $tag) = (defined $1, $xml ? $2 : lc $2);

      # Stray "=" right after the tag name (like an empty attribute name)
      $html =~ /\G=\s*/gc;

      # Attributes (only once for "<" characters in the attributes of an incomplete tag)
      my (%attrs, $closing);
      my $retry = $offset < $incomplete;
      while (!($retry && $tried{pos $html}++) && $html =~ /\G$ATTR_RE/gco) {
        my ($key, $value) = ($xml ? $1 : lc $1, $3 // $4);

        # A "<" in an unquoted value does not start a tag
        if (defined $4 && (my $first = index $4, '<') >= 0) { $unquoted{$-[4] + $first} = $+[4] }

        # Empty tag
        ++$closing and next if $key eq '/';

        $attrs{$key} = defined $value ? html_attr_unescape $value : $value;
      }

      # Incomplete tag
      if ($html !~ /\G>/gc) {
        $incomplete = pos $html if pos $html > $incomplete;
        pos($html) = $offset;
      }

      # End
      elsif ($is_end) {

        # No more content
        if (!$xml && (my $tags = $NO_MORE_CONTENT{$tag})) { _end($_, $xml, \$current) for @$tags }

        _end($tag, $xml, \$current);
        next;
      }

      # Start
      else {

        # "image" is an alias for "img"
        $tag = 'img' if !$xml && $tag eq 'image';

        # Elements nested too deeply become siblings
        $current = $current->[3] if ($depth{refaddr $current} // 0) >= $MAX_DEPTH;
        _start($tag, \%attrs, $xml, \$current);
        $depth{refaddr $current} = ($depth{refaddr $current->[3]} // 0) + 1;

        # Element without end tag (self-closing)
        _end($tag, $xml, \$current) if !$xml && $EMPTY{$tag} || ($xml || !$BLOCK{$tag}) && $closing;

        # Raw text elements (not in foreign content)
        next if $xml || !$RAW{$tag} && !$RCDATA{$tag} || _foreign($current->[3]);

        if ($tag eq 'script') {
          my ($script, $found_end) = _script_content(\$html);
          _node($current, 'raw', $script) if length $script;
          _end($tag, 0, \$current)        if $found_end;
          next;
        }

        # Without an end tag for this element, there is none for later elements of the same type either
        next if $unclosed{$tag};
        unless ($html =~ m!\G(.*?)</\Q$tag\E(?=[\s/>])[^>]*>?!gcsi) {
          $unclosed{$tag} = 1;
          next;
        }
        _node($current, $RCDATA{$tag} ? ('text', html_unescape $1) : ('raw', $1));
        _end($tag, 0, \$current);
        next;
      }
    }

    # Runaway "<"
    _node($current, 'text', '<');
    pos($html) = $offset + 1;
  }

  return $self->tree($tree);
}

sub render { _render($_[0]->tree, $_[0]->xml) }

sub tag { shift->tree(['root', _tag(@_)]) }

sub tag_to_html { _render(_tag(@_), undef) }

sub _end {
  my ($end, $xml, $current) = @_;

  # Search stack for start tag
  my $next = $$current;
  do {

    # Ignore useless end tag
    return if $next->[0] eq 'root';

    # Don’t traverse a container tag
    return if $SCOPE{$next->[1]} && $next->[1] ne $end;

    # Right tag
    return $$current = $next->[3] if $next->[1] eq $end;

    # Phrasing content can only cross phrasing content
    return if !$xml && $PHRASING{$end} && !$PHRASING{$next->[1]};

  } while $next = $next->[3];
}

sub _foreign {
  my $next = shift;

  # Search stack for SVG and MathML elements, but stop at HTML integration points
  while ($next->[0] ne 'root') {
    return 1 if $SCOPE{$next->[1]};
    return 0 if $INTEGRATION{$next->[1]};
    return 0
      if $next->[1] eq 'annotation-xml' && ($next->[2]{encoding} // '') =~ m!^(?:text/html|application/xhtml\+xml)$!i;
    $next = $next->[3];
  }

  return 0;
}

sub _node {
  my ($current, $type, $content) = @_;

  # Adjacent text belongs to the same node
  my $last = $current->[-1];
  return $last->[1] .= $content if $type eq 'text' && ref $last && $last->[0] eq 'text';

  push @$current, my $new = [$type, $content, $current];
  weaken $new->[2];
}

sub _render {
  my ($tree, $xml) = @_;

  # Tag
  my $type = $tree->[0];
  if ($type eq 'tag') {

    # Start tag
    my $tag    = $tree->[1];
    my $result = "<$tag";

    # Attributes
    for my $key (sort keys %{$tree->[2]}) {
      my $value = $tree->[2]{$key};
      $result .= $xml ? qq{ $key="$key"} : " $key" and next unless defined $value;
      $result .= qq{ $key="} . xml_escape($value) . '"';
    }

    # No children
    return $xml ? "$result />" : $EMPTY{$tag} ? "$result>" : "$result></$tag>" unless $tree->[4];

    # Children
    no warnings 'recursion';
    $result .= '>' . join '', map { _render($_, $xml) } @$tree[4 .. $#$tree];

    # End tag
    return "$result</$tag>";
  }

  # Text (escaped)
  return xml_escape $tree->[1] if $type eq 'text';

  # Raw text
  return $tree->[1] if $type eq 'raw';

  # Root
  return join '', map { _render($_, $xml) } @$tree[1 .. $#$tree] if $type eq 'root';

  # DOCTYPE
  return '<!DOCTYPE' . $tree->[1] . '>' if $type eq 'doctype';

  # Comment
  return '<!--' . $tree->[1] . '-->' if $type eq 'comment';

  # CDATA
  return '<![CDATA[' . $tree->[1] . ']]>' if $type eq 'cdata';

  # Processing instruction
  return '<?' . $tree->[1] . '?>' if $type eq 'pi';

  # Everything else
  return '';
}

sub _script_content {
  my $html  = shift;
  my $start = pos $$html;

  my $state = 0;

  while (1) {
    if   ($state == 0) { $$html =~ /\G[^<]*/gcs }
    else               { $$html =~ /\G[^<\-]*/gcs }

    my $p = pos $$html;
    return (substr($$html, $start), 0) if $p >= length $$html;

    if ($state == 0) {
      if    ($$html =~ m!\G</script(?=[\s/>])[^>]*>?!gcsi) { return (substr($$html, $start, $p - $start), 1) }
      elsif ($$html =~ /\G<!--/gcs)                        { $state = 1 }
      else                                                 { pos($$html) = $p + 1 }
    }
    elsif ($state == 1) {
      if    ($$html =~ m!\G</script(?=[\s/>])[^>]*>?!gcsi) { return (substr($$html, $start, $p - $start), 1) }
      elsif ($$html =~ /\G-->/gcs)                         { $state = 0 }
      elsif ($$html =~ m!\G<script(?=[\s/>])!gcsi)         { $state = 2 }
      else                                                 { pos($$html) = $p + 1 }
    }
    else {
      if    ($$html =~ m!\G</script(?=[\s/>])!gcsi) { $state      = 1 }
      elsif ($$html =~ /\G-->/gcs)                  { $state      = 0 }
      else                                          { pos($$html) = $p + 1 }
    }
  }
}

sub _start {
  my ($start, $attrs, $xml, $current) = @_;

  # Autoclose optional HTML elements
  if (!$xml && $$current->[0] ne 'root') {
    if (my $end = $END{$start}) { _end($end, 0, $current) }

    elsif (my $close = $CLOSE{$start}) {
      my ($allowed, $scope) = @$close;

      # Close allowed parent elements in scope
      my $parent = $$current;
      while ($parent->[0] ne 'root' && !$scope->{$parent->[1]}) {
        _end($parent->[1], 0, $current) if $allowed->{$parent->[1]};
        $parent = $parent->[3];
      }
    }
  }

  # New tag
  push @$$current, my $new = ['tag', $start, $attrs, $$current];
  weaken $new->[3];
  $$current = $new;
}

sub _tag {
  my $tree = ['tag', shift, undef, undef];

  # Content
  push @$tree, ref $_[-1] eq 'CODE' ? ['raw', pop->()] : ['text', pop] if @_ % 2;

  # Attributes
  my $attrs = $tree->[2] = {@_};
  return $tree unless exists $attrs->{data} && ref $attrs->{data} eq 'HASH';
  my $data = delete $attrs->{data};
  @$attrs{map { y/_/-/; lc "data-$_" } keys %$data} = values %$data;
  return $tree;
}

1;

=encoding utf8

=head1 NAME

Mojo::DOM::HTML - HTML/XML engine

=head1 SYNOPSIS

  use Mojo::DOM::HTML;

  # Turn HTML into DOM tree
  my $html = Mojo::DOM::HTML->new;
  $html->parse('<div><p id="a">Test</p><p id="b">123</p></div>');
  my $tree = $html->tree;

=head1 DESCRIPTION

L<Mojo::DOM::HTML> is the HTML/XML engine used by L<Mojo::DOM>, based on the L<HTML Living
Standard|https://html.spec.whatwg.org> and the L<Extensible Markup Language (XML) 1.0|https://www.w3.org/TR/xml/>.

=head1 FUNCTIONS

L<Mojo::DOM::HTML> implements the following functions, which can be imported individually.

=head2 tag_to_html

  my $str = tag_to_html 'div', id => 'foo', 'safe content';

Generate HTML/XML tag and render it right away. This is a significantly faster alternative to L</"tag"> for template
systems that have to generate a lot of tags.

=head1 ATTRIBUTES

L<Mojo::DOM::HTML> implements the following attributes.

=head2 tree

  my $tree = $html->tree;
  $html    = $html->tree(['root']);

Document Object Model. Note that this structure should only be used very carefully since it is very dynamic.

=head2 xml

  my $bool = $html->xml;
  $html    = $html->xml($bool);

Disable HTML semantics in parser and activate case-sensitivity, defaults to auto-detection based on a leading XML
declaration.

=head1 METHODS

L<Mojo::DOM::HTML> inherits all methods from L<Mojo::Base> and implements the following new ones.

=head2 parse

  $html = $html->parse('<foo bar="baz">I ♥ Mojolicious!</foo>');

Parse HTML/XML fragment.

=head2 render

  my $str = $html->render;

Render DOM to HTML/XML.

=head2 tag

  $html = $html->tag('div', id => 'foo', 'safe content');

Generate HTML/XML tag.

=head1 SEE ALSO

L<Mojolicious>, L<Mojolicious::Guides>, L<https://mojolicious.org>.

=cut
