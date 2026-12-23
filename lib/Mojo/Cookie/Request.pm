package Mojo::Cookie::Request;
use Mojo::Base 'Mojo::Cookie';

use Carp       qw(croak);
use Mojo::Util qw(quote unquote);

sub parse {
  my ($self, $str) = @_;

  my @cookies;
  for my $pair (split /;/, $str // '') {
    my ($name, $value) = split /=/, $pair, 2;
    next unless defined $name;
    $value //= '';
    s/^[ \t]+//             for $name, $value;
    s/(?<![ \t])[ \t]++\z// for $name, $value;
    push @cookies, $self->new(name => $name, value => unquote $value) if $name =~ /^[^\$]/;
  }

  return \@cookies;
}

sub to_string {
  my $self = shift;
  return '' unless length(my $name = $self->name // '');
  my $value = $self->value // '';

  # Quotes do not protect semicolons
  tr/;// and croak qq{Invalid characters in cookie "$name"} for $name, $value;

  return join '=', $name, $value =~ /[," ]/ ? quote $value : $value;
}

1;

=encoding utf8

=head1 NAME

Mojo::Cookie::Request - HTTP request cookie

=head1 SYNOPSIS

  use Mojo::Cookie::Request;

  my $cookie = Mojo::Cookie::Request->new;
  $cookie->name('foo');
  $cookie->value('bar');
  say "$cookie";

=head1 DESCRIPTION

L<Mojo::Cookie::Request> is a container for HTTP request cookies, based on L<RFC
6265|https://tools.ietf.org/html/rfc6265>.

=head1 ATTRIBUTES

L<Mojo::Cookie::Request> inherits all attributes from L<Mojo::Cookie>.

=head1 METHODS

L<Mojo::Cookie::Request> inherits all methods from L<Mojo::Cookie> and implements the following new ones.

=head2 parse

  my $cookies = Mojo::Cookie::Request->parse('f=b; g=a');

Parse cookies.

=head2 to_string

  my $str = $cookie->to_string;

Render cookie.

=head1 SEE ALSO

L<Mojolicious>, L<Mojolicious::Guides>, L<https://mojolicious.org>.

=cut
