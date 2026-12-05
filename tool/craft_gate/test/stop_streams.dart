import 'dart:async';

/// The two kinds of stream a run may be handed its stops on, each by the words
/// that tell it apart, and made new for each run: one any number may listen
/// to, and one that takes a single listener. Each hands on a stop as it is
/// added, so a test holds the moment a stop comes by where it adds it.
final stopStreams = <(String, StreamController<void> Function())>[
  (
    'a stream any number may listen to',
    () => StreamController<void>.broadcast(sync: true),
  ),
  (
    'a stream that takes one listener',
    () => StreamController<void>(sync: true),
  ),
];
