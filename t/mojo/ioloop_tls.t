use Mojo::Base -strict;

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }

use Test::More;
use Mojo::IOLoop::TLS;

plan skip_all => 'set TEST_TLS to enable this test (developer only!)' unless $ENV{TEST_TLS} || $ENV{TEST_ALL};
plan skip_all => 'IO::Socket::SSL 2.009+ required for this test!'     unless Mojo::IOLoop::TLS->can_tls;

# To regenerate all required certificates run these commands (12.12.2014)
# openssl genrsa -out ca.key 2048
# openssl req -new -key ca.key -out ca.csr -subj "/C=US/CN=ca"
# openssl req -x509 -days 7300 -key ca.key -in ca.csr -out ca.crt
#
# openssl genrsa -out server.key 2048
# openssl req -new -key server.key -out server.csr -subj "/C=US/CN=127.0.0.1"
# openssl x509 -req -days 7300 -in server.csr -out server.crt -CA ca.crt \
#   -CAkey ca.key -CAcreateserial
#
# openssl genrsa -out mojo_server.key 2048
# openssl req -new -key mojo_server.key -out mojo_server.csr -subj "/C=US/CN=mojolicious.org"
# openssl x509 -req -days 7300 -in mojo_server.csr -out mojo_server.crt -CA ca.crt \
#   -CAkey ca.key -CAcreateserial
#
# openssl genrsa -out client.key 2048
# openssl req -new -key client.key -out client.csr -subj "/C=US/CN=127.0.0.1"
# openssl x509 -req -days 7300 -in client.csr -out client.crt -CA ca.crt \
#   -CAkey ca.key -CAcreateserial
#
# openssl genrsa -out bad.key 2048
# openssl req -new -key bad.key -out bad.csr -subj "/C=US/CN=bad"
# openssl req -x509 -days 7300 -key bad.key -in bad.csr -out bad.crt
use Mojo::IOLoop;
use Scalar::Util qw(weaken);
use Mojo::Promise;

# Built-in certificate (and upgraded string)
my $loop     = Mojo::IOLoop->new;
my $upgraded = "\x01\x00\x00\x00\x00\x00\xD0\x00\x0A\x00\x0B\x00\x00\x00\x84\x0B";
utf8::upgrade $upgraded;
my ($server, $client);
my $promise = Mojo::Promise->new->ioloop($loop);
my $id      = $loop->server(
  {address => '127.0.0.1', tls => 1} => sub {
    my ($loop, $stream) = @_;
    $stream->write($upgraded => sub { shift->write('321') });
    $stream->on(close => sub { $promise->resolve });
    $stream->on(read  => sub { $server .= pop });
  }
);
my $port     = $loop->acceptor($id)->port;
my $promise2 = Mojo::Promise->new->ioloop($loop);
$loop->client(
  {port => $port, tls => 1, tls_options => {SSL_verify_mode => 0x00}} => sub {
    my ($loop, $err, $stream) = @_;
    $stream->write('tset' => sub { shift->write('123') });
    $stream->on(close => sub { $promise2->resolve });
    $stream->on(read  => sub { $client .= pop });
    $stream->timeout(0.5);
  }
);
Mojo::Promise->all($promise, $promise2)->wait;
is $server, 'tset123',        'right content';
is $client, "${upgraded}321", 'right content';

# Valid client certificate
($server, $client) = ();
my ($remove, $running, $timeout, $server_err, $server_close, $client_close);
Mojo::IOLoop->remove(Mojo::IOLoop->recurring(0 => sub { $remove++ }));
$promise = Mojo::Promise->new;
$id      = Mojo::IOLoop->server(
  address  => '127.0.0.1',
  tls      => 1,
  tls_ca   => 't/mojo/certs/ca.crt',
  tls_cert => 't/mojo/certs/server.crt',
  tls_key  => 't/mojo/certs/server.key',
  sub {
    my ($loop, $stream) = @_;
    $stream->write('test' => sub { shift->write('321') });
    $running = Mojo::IOLoop->is_running;
    $stream->on(timeout => sub { $timeout++ });
    $stream->on(
      close => sub {
        $server_close++;
        $promise->resolve;
      }
    );
    $stream->on(error => sub { $server_err = pop });
    $stream->on(read  => sub { $server .= pop });
    $stream->timeout(0.5);
  }
);
$port     = Mojo::IOLoop->acceptor($id)->port;
$promise2 = Mojo::Promise->new;
Mojo::IOLoop->client(
  port        => $port,
  tls         => 1,
  tls_cert    => 't/mojo/certs/client.crt',
  tls_key     => 't/mojo/certs/client.key',
  tls_options => {SSL_verify_mode => 0x00},
  sub {
    my ($loop, $err, $stream) = @_;
    $stream->write('tset' => sub { shift->write('123') });
    $stream->on(
      close => sub {
        $client_close++;
        $promise2->resolve;
      }
    );
    $stream->on(read => sub { $client .= pop });
  }
);
Mojo::Promise->all($promise, $promise2)->wait;
is $server,       'tset123', 'right content';
is $client,       'test321', 'right content';
is $timeout,      1,         'server emitted timeout event once';
is $server_close, 1,         'server emitted close event once';
is $client_close, 1,         'client emitted close event once';
ok $running,     'loop was running';
ok !$remove,     'event removed successfully';
ok !$server_err, 'no error';

# Invalid client certificate
my $client_err;
Mojo::IOLoop->client(
  port     => $port,
  tls      => 1,
  tls_cert => 't/mojo/certs/bad.crt',
  tls_key  => 't/mojo/certs/bad.key',
  sub {
    shift->stop;
    $client_err = shift;
  }
);
Mojo::IOLoop->start;
ok $client_err, 'has error';

# Missing client certificate
($server_err, $client_err) = ();
Mojo::IOLoop->client(
  {port => $port, tls => 1} => sub {
    shift->stop;
    $client_err = shift;
  }
);
Mojo::IOLoop->start;
ok !$server_err, 'no error';
ok $client_err,  'has error';

# Invalid certificate authority (server)
$loop = Mojo::IOLoop->new;
($server_err, $client_err) = ();
$id = $loop->server(
  address  => '127.0.0.1',
  tls      => 1,
  tls_ca   => 'no cert',
  tls_cert => 't/mojo/certs/server.crt',
  tls_key  => 't/mojo/certs/server.key',
  sub { $server_err = 'accepted' }
);
$port = $loop->acceptor($id)->port;
$loop->client(
  port     => $port,
  tls      => 1,
  tls_cert => 't/mojo/certs/client.crt',
  tls_key  => 't/mojo/certs/client.key',
  sub {
    shift->stop;
    $client_err = shift;
  }
);
$loop->start;
ok !$server_err, 'no error';
ok $client_err,  'has error';

# Valid client and server certificates
($running, $timeout, $server, $server_err, $server_close) = ();
($client, $client_close) = ();
$promise = Mojo::Promise->new;
$id      = Mojo::IOLoop->server(
  address  => '127.0.0.1',
  tls      => 1,
  tls_ca   => 't/mojo/certs/ca.crt',
  tls_cert => 't/mojo/certs/server.crt',
  tls_key  => 't/mojo/certs/server.key',
  sub {
    my ($loop, $stream) = @_;
    $stream->write('test' => sub { shift->write('321') });
    $running = Mojo::IOLoop->is_running;
    $stream->on(
      close => sub {
        $server_close++;
        $promise->resolve;
      }
    );
    $stream->on(error => sub { $server_err = pop });
    $stream->on(read  => sub { $server .= pop });
  }
);
$port     = Mojo::IOLoop->acceptor($id)->port;
$promise2 = Mojo::Promise->new;
Mojo::IOLoop->client(
  port     => $port,
  tls      => 1,
  tls_ca   => 't/mojo/certs/ca.crt',
  tls_cert => 't/mojo/certs/client.crt',
  tls_key  => 't/mojo/certs/client.key',
  sub {
    my ($loop, $err, $stream) = @_;
    $stream->write('tset' => sub { shift->write('123') });
    $stream->on(timeout => sub { $timeout++ });
    $stream->on(
      close => sub {
        $client_close++;
        $promise2->resolve;
      }
    );
    $stream->on(read => sub { $client .= pop });
    $stream->timeout(0.5);
  }
);
Mojo::Promise->all($promise, $promise2)->wait;
is $server,       'tset123', 'right content';
is $client,       'test321', 'right content';
is $timeout,      1,         'server emitted timeout event once';
is $server_close, 1,         'server emitted close event once';
is $client_close, 1,         'client emitted close event once';
ok $running,     'loop was running';
ok !$server_err, 'no error';

# Invalid server certificate (unsigned)
$loop = Mojo::IOLoop->new;
($server_err, $client_err) = ();
$id = $loop->server(
  address  => '127.0.0.1',
  tls      => 1,
  tls_cert => 't/mojo/certs/bad.crt',
  tls_key  => 't/mojo/certs/bad.key',
  sub { $server_err = 'accepted' }
);
$port = $loop->acceptor($id)->port;
$loop->client(
  port   => $port,
  tls    => 1,
  tls_ca => 't/mojo/certs/ca.crt',
  sub {
    shift->stop;
    $client_err = shift;
  }
);
$loop->start;
ok !$server_err, 'no error';
ok $client_err,  'has error';

# Invalid server certificate (hostname)
$loop = Mojo::IOLoop->new;
($server_err, $client_err) = ();
$id = $loop->server(
  address  => '127.0.0.1',
  tls      => 1,
  tls_cert => 't/mojo/certs/bad.crt',
  tls_key  => 't/mojo/certs/bad.key',
  sub { $server_err = 'accepted' }
);
$port = $loop->acceptor($id)->port;
$loop->client(
  address => '127.0.0.1',
  port    => $port,
  tls     => 1,
  tls_ca  => 't/mojo/certs/ca.crt',
  sub {
    shift->stop;
    $client_err = shift;
  }
);
$loop->start;
ok !$server_err, 'no error';
ok $client_err,  'has error';

# Invalid certificate authority (client)
$loop = Mojo::IOLoop->new;
($server_err, $client_err) = ();
$id = $loop->server(
  address  => '127.0.0.1',
  tls      => 1,
  tls_cert => 't/mojo/certs/bad.crt',
  tls_key  => 't/mojo/certs/bad.key',
  sub { $server_err = 'accepted' }
);
$port = $loop->acceptor($id)->port;
$loop->client(
  port   => $port,
  tls    => 1,
  tls_ca => 'no cert',
  sub {
    shift->stop;
    $client_err = shift;
  }
);
$loop->start;
ok !$server_err, 'no error';
ok $client_err,  'has error';

# Ignore invalid client certificate
$loop = Mojo::IOLoop->new;
my ($cipher, $version);
($server, $client, $client_err) = ();
$id = $loop->server(
  address     => '127.0.0.1',
  tls         => 1,
  tls_ca      => 't/mojo/certs/ca.crt',
  tls_cert    => 't/mojo/certs/server.crt',
  tls_key     => 't/mojo/certs/server.key',
  tls_options => {SSL_verify_mode => 0x00, SSL_cipher_list => 'AES256-SHA:ALL'},
  sub {
    my ($loop, $stream) = @_;
    $stream->on(close => sub { $loop->stop });
    $server = 'accepted';
  }
);
$port = $loop->acceptor($id)->port;
$loop->client(
  port        => $port,
  tls         => 1,
  tls_cert    => 't/mojo/certs/bad.crt',
  tls_key     => 't/mojo/certs/bad.key',
  tls_options => {SSL_verify_mode => 0x00},
  sub {
    my ($loop, $err, $stream) = @_;
    $stream->timeout(0.5);
    $client_err = $err;
    $client     = 'connected';
    my $handle = $stream->handle;
    $cipher  = $handle->get_cipher;
    $version = $handle->get_sslversion;
  }
);
$loop->start;
is $server, 'accepted',  'right result';
is $client, 'connected', 'right result';
ok !$client_err, 'no error';
my $expect = $version eq 'TLSv1_3' ? 'TLS_AES_256_GCM_SHA384' : 'AES256-SHA';
is $cipher, $expect, "$expect has been negotiated";

# Ignore missing client certificate
($server, $client, $client_err) = ();
$id = Mojo::IOLoop->server(
  address     => '127.0.0.1',
  tls         => 1,
  tls_ca      => 't/mojo/certs/ca.crt',
  tls_cert    => 't/mojo/certs/server.crt',
  tls_key     => 't/mojo/certs/server.key',
  tls_options => {SSL_verify_mode => 0x01, SSL_version => 'TLSv1_2'},
  sub { $server = 'accepted' }
);
$port = Mojo::IOLoop->acceptor($id)->port;
Mojo::IOLoop->client(
  {port => $port, tls => 1, tls_options => {SSL_verify_mode => 0x00}} => sub {
    shift->stop;
    $client     = 'connected';
    $client_err = shift;
  }
);
Mojo::IOLoop->start;
is $server, 'accepted',  'right result';
is $client, 'connected', 'right result';
ok !$client_err, 'no error';

subtest 'ALPN' => sub {
  plan skip_all => 'ALPN support required!' unless IO::Socket::SSL->can_alpn;
  my ($server_proto, $client_proto);
  $id = Mojo::IOLoop->server(
    address     => '127.0.0.1',
    tls         => 1,
    tls_options => {SSL_alpn_protocols => ['foo', 'bar', 'baz']},
    sub {
      my ($loop, $stream) = @_;
      $server_proto = $stream->handle->alpn_selected;
      $stream->close;
    }
  );
  $port = Mojo::IOLoop->acceptor($id)->port;
  Mojo::IOLoop->client(
    port        => $port,
    tls         => 1,
    tls_options => {SSL_alpn_protocols => ['baz', 'bar'], SSL_verify_mode => 0x00},
    sub {
      my ($loop, $err, $stream) = @_;
      $client_proto = $stream->handle->alpn_selected;
      $stream->on(close => sub { Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  is $server_proto, 'baz', 'right protocol';
  is $client_proto, 'baz', 'right protocol';
};

subtest 'conditionally override SSL_hostname' => sub {
  plan skip_all => 'SNI support required!' unless IO::Socket::SSL->can_client_sni;
  my $sni;
  $id = Mojo::IOLoop->server(
    address => '127.0.0.1',
    tls     => 1,
    sub {
      my ($loop, $stream) = @_;
      $sni = $stream->handle->get_servername;
      $stream->close;
    }
  );
  $port = Mojo::IOLoop->acceptor($id)->port;
  Mojo::IOLoop->client(
    port        => $port,
    tls         => 1,
    tls_options => {SSL_hostname => "mojolicious.org", SSL_verify_mode => 0x00},
    sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  is $sni, 'mojolicious.org', 'right sni';
};

subtest 'can disable SNI' => sub {
  plan skip_all => 'SNI support required!' unless IO::Socket::SSL->can_client_sni;

  my ($sni, $id, $port);
  $id = Mojo::IOLoop->server(
    address => '127.0.0.1',
    tls     => 1,
    sub {
      my ($loop, $stream) = @_;
      $sni = $stream->handle->get_servername;
      $stream->close;
    }
  );
  $port = Mojo::IOLoop->acceptor($id)->port;
  Mojo::IOLoop->client(
    port        => $port,
    tls         => 1,
    tls_options => {SSL_hostname => "", SSL_verify_mode => 0x00},
    sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  ok !$sni, 'sni disabled';
};

subtest 'SNI defaults to address' => sub {
  plan skip_all => 'SNI support required!' unless IO::Socket::SSL->can_client_sni;

  my ($sni, $id, $port);
  $id = Mojo::IOLoop->server(
    address => 'localhost',
    tls     => 1,
    sub {
      my ($loop, $stream) = @_;
      $sni = $stream->handle->get_servername;
      $stream->close;
    }
  );
  $port = Mojo::IOLoop->acceptor($id)->port;
  Mojo::IOLoop->client(
    address     => 'localhost',
    port        => $port,
    tls         => 1,
    tls_options => {SSL_verify_mode => 0x00},
    sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { Mojo::IOLoop->stop });
    }
  );
  Mojo::IOLoop->start;
  is $sni, 'localhost', 'sni defaults to address';
};

subtest 'valid certificates with custom verifycn_name' => sub {
  my ($client_err, $server_err, $running) = ();
  my $promise = Mojo::Promise->new;
  my $id      = Mojo::IOLoop->server(
    address  => '127.0.0.1',
    tls      => 1,
    tls_ca   => 't/mojo/certs/ca.crt',
    tls_cert => 't/mojo/certs/mojo_server.crt',
    tls_key  => 't/mojo/certs/mojo_server.key',
    sub {
      my ($loop, $stream) = @_;
      $running = Mojo::IOLoop->is_running;
      $stream->on(close => sub { $promise->resolve; });
      $stream->on(error => sub { $server_err = pop });
    }
  );
  my $port     = Mojo::IOLoop->acceptor($id)->port;
  my $promise2 = Mojo::Promise->new;
  Mojo::IOLoop->client(
    port        => $port,
    tls         => 1,
    tls_ca      => 't/mojo/certs/ca.crt',
    tls_cert    => 't/mojo/certs/client.crt',
    tls_key     => 't/mojo/certs/client.key',
    tls_options => {SSL_verifycn_name => "mojolicious.org"},
    sub {
      my ($loop, $err, $stream) = @_;
      $stream->on(close => sub { $promise2->resolve; });
      $stream->on(error => sub { $client_err = pop });
      $stream->close;
    }
  );
  Mojo::Promise->all($promise, $promise2)->wait;
  ok $running,     'loop was running';
  ok !$server_err, 'no server error';
  ok !$client_err, 'no client error';
};

subtest 'TLS handshake timeout' => sub {
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, shift };
  my $accepted;
  my $options = {SSL_create_ctx_callback => sub {$accepted}};
  weaken(my $cb = $options->{SSL_create_ctx_callback});
  my $id = Mojo::IOLoop->server(
    {address => '127.0.0.1', tls => 1, tls_options => $options, tls_timeout => 0.5} => sub { $accepted++ });
  my $port = Mojo::IOLoop->acceptor($id)->port;

  # Only the connection should keep the callback alive
  Mojo::IOLoop->acceptor($id)->on(
    handshake => sub {
      Mojo::IOLoop->next_tick(sub { %$options = () });
    }
  );
  my $idle = IO::Socket::IP->new(PeerAddr => '127.0.0.1', PeerPort => $port);
  my $closed;
  Mojo::IOLoop->singleton->reactor->io($idle => sub { $closed = !$idle->sysread(my $buffer, 1); Mojo::IOLoop->stop })
    ->watch($idle, 1, 0);
  my $timeout = Mojo::IOLoop->timer(5 => sub { Mojo::IOLoop->stop });
  Mojo::IOLoop->start;
  Mojo::IOLoop->remove($timeout);
  Mojo::IOLoop->singleton->reactor->remove($idle);
  Mojo::IOLoop->remove($id);
  ok $closed,    'connection has been closed';
  ok !$accepted, 'connection has not been accepted';
  ok !$cb,       'connection has been destroyed';
  is_deeply \@warnings, [], 'no warnings';
};

subtest 'Connection limit' => sub {
  my $loop     = Mojo::IOLoop->new->max_connections(2);
  my $accepted = 0;
  my $id       = $loop->server(address => '127.0.0.1', tls => 1, sub { $accepted++ });
  my $acceptor = $loop->acceptor($id);
  my $port     = $acceptor->port;
  my $timeout;
  $loop->timer(5 => sub { $timeout++; shift->stop });

  my @handshakes;
  $acceptor->on(handshake => sub { push @handshakes, pop });

  subtest 'TLS handshakes in progress' => sub {
    my @idle = map { IO::Socket::IP->new(PeerAddr => '127.0.0.1', PeerPort => $port) } 1 .. 2;
    $loop->one_tick until !$acceptor->is_accepting || $timeout;
    ok !$acceptor->is_accepting, 'not accepting connections';
    is $accepted,          0, 'no connections accepted';
    is scalar @handshakes, 2, 'two handshakes started';
    isa_ok $handshakes[0], 'Mojo::IOLoop::TLS', 'right object';
  };

  subtest 'Failed TLS handshakes' => sub {
    $loop->one_tick until $acceptor->is_accepting || $timeout;
    ok $acceptor->is_accepting, 'accepting connections again';
  };

  subtest 'Finished TLS handshake' => sub {
    my ($err, $stream);
    $loop->client(
      {port => $port, tls => 1, tls_options => {SSL_verify_mode => 0x00}} => sub {
        (my $loop, $err, $stream) = @_;
        $loop->stop;
      }
    );
    $loop->start;
    ok !$err, 'no error';
    $loop->one_tick until $accepted || $timeout;
    is $accepted, 1, 'one connection accepted';
    ok $acceptor->is_accepting, 'still accepting connections';
  };
};

done_testing();
