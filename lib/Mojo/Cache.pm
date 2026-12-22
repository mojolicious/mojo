package Mojo::Cache;
use Mojo::Base -base;

has 'max_keys' => 100;

sub get {
  return undef unless my $entry = $_[0]{cache}{$_[1]};
  $entry->[1] ||= 1;
  return $entry->[0];
}

sub set {
  my ($self, $key, $value) = @_;

  return $self unless (my $max = $self->max_keys) > 0;

  # Replacing a value does not make the cache any larger
  my $cache = $self->{cache} //= {};
  if (my $entry = $cache->{$key}) { $entry->[0] = $value; return $self }

  # Entries used since the last eviction get a second chance, so popular ones survive many distinct keys
  my $queue = $self->{queue} //= [];
  while (@$queue >= $max) {
    my $old = shift @$queue;
    $cache->{$old}[1] ? ($cache->{$old}[1] = 0, push @$queue, $old) : delete $cache->{$old};
  }
  push @$queue, $key;
  $cache->{$key} = [$value];

  return $self;
}

1;

=encoding utf8

=head1 NAME

Mojo::Cache - Naive in-memory cache

=head1 SYNOPSIS

  use Mojo::Cache;

  my $cache = Mojo::Cache->new(max_keys => 50);
  $cache->set(foo => 'bar');
  my $foo = $cache->get('foo');

=head1 DESCRIPTION

L<Mojo::Cache> is a naive in-memory cache with size limits. Recently used entries are kept, and the oldest unused entries
are removed first.

=head1 ATTRIBUTES

L<Mojo::Cache> implements the following attributes.

=head2 max_keys

  my $max = $cache->max_keys;
  $cache  = $cache->max_keys(50);

Maximum number of cache keys, defaults to C<100>. Setting the value to C<0> will disable caching.

=head1 METHODS

L<Mojo::Cache> inherits all methods from L<Mojo::Base> and implements the following new ones.

=head2 get

  my $value = $cache->get('foo');

Get cached value.

=head2 set

  $cache = $cache->set(foo => 'bar');

Set cached value.

=head1 SEE ALSO

L<Mojolicious>, L<Mojolicious::Guides>, L<https://mojolicious.org>.

=cut
