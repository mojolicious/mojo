use Mojo::Base -strict;

use Test::More;
use Compress::Raw::Zlib;
use Mojo::Transaction::WebSocket;
use Mojo::WebSocket qw(WS_BINARY WS_CLOSE WS_CONTINUATION WS_PING WS_PONG WS_TEXT), qw(build_frame parse_frame);

subtest 'Simple text frame roundtrip' => sub {
  my $bytes = build_frame 0, 1, 0, 0, 0, WS_TEXT, 'whatever';
  is $bytes, "\x81\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               1,          'fin flag is set';
  is $frame->[1],                               0,          'rsv1 flag is not set';
  is $frame->[2],                               0,          'rsv2 flag is not set';
  is $frame->[3],                               0,          'rsv3 flag is not set';
  is $frame->[4],                               1,          'text frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 1, 0, 0, 0, 1, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple ping frame roundtrip' => sub {
  my $bytes = build_frame 0, 1, 0, 0, 0, WS_PING, 'whatever';
  is $bytes, "\x89\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               1,          'fin flag is set';
  is $frame->[1],                               0,          'rsv1 flag is not set';
  is $frame->[2],                               0,          'rsv2 flag is not set';
  is $frame->[3],                               0,          'rsv3 flag is not set';
  is $frame->[4],                               9,          'ping frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 1, 0, 0, 0, 9, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple pong frame roundtrip' => sub {
  my $bytes = build_frame 0, 1, 0, 0, 0, WS_PONG, 'whatever';
  is $bytes, "\x8a\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                                1,          'fin flag is set';
  is $frame->[1],                                0,          'rsv1 flag is not set';
  is $frame->[2],                                0,          'rsv2 flag is not set';
  is $frame->[3],                                0,          'rsv3 flag is not set';
  is $frame->[4],                                10,         'pong frame';
  is $frame->[5],                                'whatever', 'right payload';
  is build_frame(0, 1, 0, 0, 0, 10, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple text frame roundtrip with all flags set' => sub {
  my $bytes = build_frame 0, 1, 1, 1, 1, 1, 'whatever';
  is $bytes, "\xf1\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               1,          'fin flag is set';
  is $frame->[1],                               1,          'rsv1 flag is set';
  is $frame->[2],                               1,          'rsv2 flag is set';
  is $frame->[3],                               1,          'rsv3 flag is set';
  is $frame->[4],                               1,          'text frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 1, 1, 1, 1, 1, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple text frame roundtrip without FIN bit' => sub {
  my $bytes = build_frame 0, 0, 0, 0, 0, 1, 'whatever';
  is $bytes, "\x01\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               0,          'fin flag is not set';
  is $frame->[1],                               0,          'rsv1 flag is not set';
  is $frame->[2],                               0,          'rsv2 flag is not set';
  is $frame->[3],                               0,          'rsv3 flag is not set';
  is $frame->[4],                               1,          'text frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 0, 0, 0, 0, 1, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple text frame roundtrip with RSV1 flags set' => sub {
  my $bytes = build_frame(0, 1, 1, 0, 0, 1, 'whatever');
  is $bytes, "\xc1\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               1,          'fin flag is set';
  is $frame->[1],                               1,          'rsv1 flag is set';
  is $frame->[2],                               0,          'rsv2 flag is not set';
  is $frame->[3],                               0,          'rsv3 flag is not set';
  is $frame->[4],                               1,          'text frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 1, 1, 0, 0, 1, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple continuation frame roundtrip with RSV2 flags set' => sub {
  my $bytes = build_frame(0, 1, 0, 1, 0, WS_CONTINUATION, 'whatever');
  is $bytes, "\xa0\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               1,          'fin flag is set';
  is $frame->[1],                               0,          'rsv1 flag is not set';
  is $frame->[2],                               1,          'rsv2 flag is set';
  is $frame->[3],                               0,          'rsv3 flag is not set';
  is $frame->[4],                               0,          'continuation frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 1, 0, 1, 0, 0, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple text frame roundtrip with RSV3 flags set' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 1, 1, 'whatever');
  is $bytes, "\x91\x08\x77\x68\x61\x74\x65\x76\x65\x72", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                               1,          'fin flag is set';
  is $frame->[1],                               0,          'rsv1 flag is not set';
  is $frame->[2],                               0,          'rsv2 flag is not set';
  is $frame->[3],                               1,          'rsv3 flag is set';
  is $frame->[4],                               1,          'text frame';
  is $frame->[5],                               'whatever', 'right payload';
  is build_frame(0, 1, 0, 0, 1, 1, 'whatever'), $bytes,     'frames are equal';
};

subtest 'Simple binary frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, WS_BINARY, 'works');
  is $bytes, "\x82\x05\x77\x6f\x72\x6b\x73", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                                     1,       'fin flag is set';
  is $frame->[1],                                     0,       'rsv1 flag is not set';
  is $frame->[2],                                     0,       'rsv2 flag is not set';
  is $frame->[3],                                     0,       'rsv3 flag is not set';
  is $frame->[4],                                     2,       'binary frame';
  is $frame->[5],                                     'works', 'right payload';
  is $bytes = build_frame(0, 1, 0, 0, 0, 2, 'works'), $bytes,  'frames are equal';
};

subtest 'Masked text frame roundtrip' => sub {
  my $bytes = build_frame 1, 1, 0, 0, 0, 1, 'also works';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0], 1,            'fin flag is set';
  is $frame->[1], 0,            'rsv1 flag is not set';
  is $frame->[2], 0,            'rsv2 flag is not set';
  is $frame->[3], 0,            'rsv3 flag is not set';
  is $frame->[4], 1,            'text frame';
  is $frame->[5], 'also works', 'right payload';
  isnt(build_frame(0, 1, 0, 0, 0, 2, 'also works'), $bytes, 'frames are not equal');
};

subtest 'Masked binary frame roundtrip' => sub {
  my $bytes = build_frame(1, 1, 0, 0, 0, 2, 'just works');
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0], 1,            'fin flag is set';
  is $frame->[1], 0,            'rsv1 flag is not set';
  is $frame->[2], 0,            'rsv2 flag is not set';
  is $frame->[3], 0,            'rsv3 flag is not set';
  is $frame->[4], 2,            'binary frame';
  is $frame->[5], 'just works', 'right payload';
  isnt(build_frame(0, 1, 0, 0, 0, 2, 'just works'), $bytes, 'frames are not equal');
};

subtest 'One-character text frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, 1, 'a');
  is $bytes, "\x81\x01\x61", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                        1,      'fin flag is set';
  is $frame->[1],                        0,      'rsv1 flag is not set';
  is $frame->[2],                        0,      'rsv2 flag is not set';
  is $frame->[3],                        0,      'rsv3 flag is not set';
  is $frame->[4],                        1,      'text frame';
  is $frame->[5],                        'a',    'right payload';
  is build_frame(0, 1, 0, 0, 0, 1, 'a'), $bytes, 'frames are equal';
};

subtest 'One-byte binary frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, 2, 'a');
  is $bytes, "\x82\x01\x61", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                                 1,      'fin flag is set';
  is $frame->[1],                                 0,      'rsv1 flag is not set';
  is $frame->[2],                                 0,      'rsv2 flag is not set';
  is $frame->[3],                                 0,      'rsv3 flag is not set';
  is $frame->[4],                                 2,      'binary frame';
  is $frame->[5],                                 'a',    'right payload';
  is $bytes = build_frame(0, 1, 0, 0, 0, 2, 'a'), $bytes, 'frames are equal';
};

subtest '16-bit text frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, 1, 'hi' x 10000);
  is $bytes, "\x81\x7e\x4e\x20" . ("\x68\x69" x 10000), 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                                 1,            'fin flag is set';
  is $frame->[1],                                 0,            'rsv1 flag is not set';
  is $frame->[2],                                 0,            'rsv2 flag is not set';
  is $frame->[3],                                 0,            'rsv3 flag is not set';
  is $frame->[4],                                 1,            'text frame';
  is $frame->[5],                                 'hi' x 10000, 'right payload';
  is build_frame(0, 1, 0, 0, 0, 1, 'hi' x 10000), $bytes,       'frames are equal';
};

subtest '64-bit text frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, 1, 'hi' x 200000);
  is $bytes, "\x81\x7f\x00\x00\x00\x00\x00\x06\x1a\x80" . ("\x68\x69" x 200000), 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 500000;
  is $frame->[0],                                  1,             'fin flag is set';
  is $frame->[1],                                  0,             'rsv1 flag is not set';
  is $frame->[2],                                  0,             'rsv2 flag is not set';
  is $frame->[3],                                  0,             'rsv3 flag is not set';
  is $frame->[4],                                  1,             'text frame';
  is $frame->[5],                                  'hi' x 200000, 'right payload';
  is build_frame(0, 1, 0, 0, 0, 1, 'hi' x 200000), $bytes,        'frames are equal';
};

subtest 'Empty text frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, 1, '');
  is $bytes, "\x81\x00", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                       1,      'fin flag is set';
  is $frame->[1],                       0,      'rsv1 flag is not set';
  is $frame->[2],                       0,      'rsv2 flag is not set';
  is $frame->[3],                       0,      'rsv3 flag is not set';
  is $frame->[4],                       1,      'text frame';
  is $frame->[5],                       '',     'no payload';
  is build_frame(0, 1, 0, 0, 0, 1, ''), $bytes, 'frames are equal';
};

subtest 'Empty close frame roundtrip' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, WS_CLOSE, '');
  is $bytes, "\x88\x00", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0],                       1,      'fin flag is set';
  is $frame->[1],                       0,      'rsv1 flag is not set';
  is $frame->[2],                       0,      'rsv2 flag is not set';
  is $frame->[3],                       0,      'rsv3 flag is not set';
  is $frame->[4],                       8,      'close frame';
  is $frame->[5],                       '',     'no payload';
  is build_frame(0, 1, 0, 0, 0, 8, ''), $bytes, 'frames are equal';
};

subtest 'Masked empty binary frame roundtrip' => sub {
  my $bytes = build_frame(1, 1, 0, 0, 0, 2, '');
  my $frame = parse_frame \(my $dummy = $bytes), 262144;
  is $frame->[0], 1,  'fin flag is set';
  is $frame->[1], 0,  'rsv1 flag is not set';
  is $frame->[2], 0,  'rsv2 flag is not set';
  is $frame->[3], 0,  'rsv3 flag is not set';
  is $frame->[4], 2,  'binary frame';
  is $frame->[5], '', 'no payload';
  isnt(build_frame(0, 1, 0, 0, 0, 2, ''), $bytes, 'frames are not equal');
};

subtest 'Size limit' => sub {
  my $bytes = build_frame(0, 1, 0, 0, 0, WS_BINARY, 'works');
  is $bytes, "\x82\x05\x77\x6f\x72\x6b\x73", 'right frame';
  my $frame = parse_frame \(my $dummy = $bytes), 4;
  ok $frame,      'true';
  ok !ref $frame, 'not a reference';
};

subtest 'Incomplete frame' => sub {
  is parse_frame(\(my $dummy = "\x82\x05\x77\x6f\x72\x6b"), 262144), undef, 'incomplete frame';
};

subtest 'Fragmented message' => sub {
  my $fragmented = Mojo::Transaction::WebSocket->new;
  my $text;
  $fragmented->on(text => sub { $text = pop });
  $fragmented->parse_message([0, 0, 0, 0, WS_TEXT, 'wo']);
  ok !$text, 'text event has not been emitted yet';
  $fragmented->parse_message([0, 0, 0, 0, WS_CONTINUATION, 'r']);
  ok !$text, 'text event has not been emitted yet';
  $fragmented->parse_message([1, 0, 0, 0, WS_CONTINUATION, 'ks!']);
  is $text, 'works!', 'right payload';
};

subtest 'Compressed binary message' => sub {
  my $compressed = Mojo::Transaction::WebSocket->new({compressed => 1});
  my $frame      = $compressed->build_message({binary => 'just works'});
  is $frame->[0], 1,         'fin flag is set';
  is $frame->[1], 1,         'rsv1 flag is set';
  is $frame->[2], 0,         'rsv2 flag is not set';
  is $frame->[3], 0,         'rsv3 flag is not set';
  is $frame->[4], WS_BINARY, 'binary frame';
  ok $frame->[5], 'has payload';
  my $uncompressed = Mojo::Transaction::WebSocket->new;
  my $frame2       = $uncompressed->build_message({binary => 'just works'});
  is $frame2->[0], 1,         'fin flag is set';
  is $frame2->[1], 0,         'rsv1 flag is not set';
  is $frame2->[2], 0,         'rsv2 flag is not set';
  is $frame2->[3], 0,         'rsv3 flag is not set';
  is $frame2->[4], WS_BINARY, 'binary frame';
  ok $frame2->[5], 'has payload';
  isnt $frame->[5], $frame2->[5],                                                'different payload';
  is $frame2->[5],  $uncompressed->build_message({binary => 'just works'})->[5], 'same payload';
};

subtest 'Message size limit' => sub {
  subtest 'Frame too large' => sub {
    my $tx = Mojo::Transaction::WebSocket->new(max_websocket_size => 5);
    $tx->server_read(build_frame 0, 1, 0, 0, 0, WS_TEXT, 'too large');
    $tx->server_read('x' x 1000);
    is $tx->server_write, build_frame(0, 1, 0, 0, 0, WS_CLOSE, pack('n', 1009)), 'one close frame';
  };

  subtest 'Fragmented message too large' => sub {
    my $tx = Mojo::Transaction::WebSocket->new(max_websocket_size => 5);
    $tx->server_read(build_frame(0, 0, 0, 0, 0, WS_TEXT, 'test') x 3);
    is $tx->server_write, build_frame(0, 1, 0, 0, 0, WS_CLOSE, pack('n', 1009)), 'one close frame';
  };
};

subtest 'Frames after close frame' => sub {
  my $tx = Mojo::Transaction::WebSocket->new;
  my @messages;
  $tx->on(message => sub { push @messages, pop });
  my $close = build_frame 0, 1, 0, 0, 0, WS_CLOSE, pack('n', 1000);
  $tx->server_read(
    build_frame(0, 1, 0, 0, 0, WS_TEXT, 'one') . $close x 3 . build_frame(0, 1, 0, 0, 0, WS_TEXT, 'two'));
  $tx->server_read(build_frame 0, 1, 0, 0, 0, WS_TEXT, 'three');
  is_deeply \@messages, ['one'], 'right messages';
  is $tx->server_write, $close, 'one close frame';
};

subtest 'Too many pings' => sub {
  my $tx = Mojo::Transaction::WebSocket->new;
  my ($drain, $expected) = (0, '');
  $tx->on(drain => sub { $drain++ });
  $tx->server_read(build_frame 0, 1, 0, 0, 0, WS_PING, $_) for 1 .. 150;
  $expected .= build_frame 0, 1, 0, 0, 0, WS_PONG, $_ for 1 .. 100;
  is $tx->server_write, $expected,                                'limited number of pongs';
  is $drain,            0,                                        'not drained yet';
  is $tx->server_write, build_frame(0, 1, 0, 0, 0, WS_PONG, 150), 'pong for most recent ping';
  is $drain,            1,                                        'drained once';
  is $tx->server_write, '',                                       'nothing to write';
  $tx->server_read(build_frame 0, 1, 0, 0, 0, WS_PING, 151);
  is $tx->server_write, build_frame(0, 1, 0, 0, 0, WS_PONG, 151), 'pong for new ping';

  $tx->server_read(build_frame 0, 1, 0, 0, 0, WS_PING, $_) for 1 .. 150;
  $tx->finish;
  like $tx->server_write, qr/\x88\x00$/, 'close frame after pongs';
  is $tx->server_write, '', 'no pong after close frame';
  ok $tx->is_finished, 'transaction is finished';
};

subtest 'Compressed fragmented message' => sub {
  my $fragmented_compressed = Mojo::Transaction::WebSocket->new({compressed => 1});
  my $text                  = undef;
  $fragmented_compressed->on(message => sub { $text = pop });
  my $compressed_payload = $fragmented_compressed->build_message({text => 'just works'})->[5];
  ok !$text, 'message event has not been emitted yet';
  $fragmented_compressed->parse_message([0, 1, 0, 0, WS_TEXT, substr($compressed_payload, 0, 3)]);
  ok !$text, 'message event has not been emitted yet';
  $fragmented_compressed->parse_message([0, 0, 0, 0, WS_CONTINUATION, substr($compressed_payload, 3, 3)]);
  ok !$text, 'message event has not been emitted yet';
  $fragmented_compressed->parse_message([1, 0, 0, 0, WS_CONTINUATION, substr($compressed_payload, 6)]);
  is $text, 'just works', 'decoded correctly';
};

subtest 'Many compressed messages in one read' => sub {
  my $ws = Mojo::Transaction::WebSocket->new({compressed => 1, max_websocket_size => 1000});
  my @got;
  $ws->on(message => sub { push @got, length pop });
  my $frames = join '', map { build_frame 1, @{$ws->build_message({text => 'a' x $_})} } 401 .. 410;

  $ws->server_read($frames . substr($frames, 0, 5));
  is_deeply \@got, [401 .. 403], 'first messages';
  $ws->server_read('') for 1 .. 3;
  is_deeply \@got, [401 .. 410], 'all messages in the right order';
  $ws->server_read(substr $frames, 5);
  is_deeply [@got[10 .. 12]], [401 .. 403], 'incomplete frame has been preserved';

  $ws->finish->server_read('');
  is scalar @got, 13, 'no more messages after close frame';
};

subtest 'Compressed messages are independently decodable per message' => sub {
  my $tx       = Mojo::Transaction::WebSocket->new({compressed => 1});
  my @payloads = map {qq[{"action":"heartbeat","client_ts":$_}]} 1 .. 3;

  for my $i (0 .. $#payloads) {
    my $frame = $tx->build_message({text => $payloads[$i]});

    my $inflate = Compress::Raw::Zlib::Inflate->new(WindowBits => -15, LimitOutput => 1, Bufsize => 65536);
    my $data    = $frame->[5] . "\x00\x00\xff\xff";
    my $status  = $inflate->inflate($data, my $out);

    cmp_ok $status, '==', Z_OK, "message @{[$i + 1]} inflates without error";
    is length $data, 0,             "message @{[$i + 1]} fully consumed";
    is $out,         $payloads[$i], "message @{[$i + 1]} round-trips";
  }
};

subtest 'Compressed messages round-trip between two transactions' => sub {
  my $sender = Mojo::Transaction::WebSocket->new({compressed => 1});
  my $peer   = Mojo::Transaction::WebSocket->new({compressed => 1});

  my @got;
  $peer->on(message => sub { push @got, pop });

  my @payloads = map {qq[{"action":"heartbeat","client_ts":$_}]} 1 .. 3;
  $peer->parse_message($sender->build_message({text => $_})) for @payloads;

  is_deeply \@got, \@payloads, 'all messages decoded';
};

done_testing();
