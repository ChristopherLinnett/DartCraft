// The typed values the JSON writer's tests stand in the place of an app's own: each answers what its `toJson()` says
// and nothing else, so a test sees what the writer does with the answer.

import 'package:dart_craft/dart_craft.dart';

/// A typed value that writes itself as itself, so asking it never reaches JSON.
final class SelfWriting implements JsonRepresentable {
  @override
  Object? toJson() => this;
}

/// A value whose JSON is no JSON: asking it writes what an engine cannot read.
final class LatePoint implements JsonRepresentable {
  LatePoint(this.at);

  final DateTime at;

  @override
  Object? toJson() => at;
}

/// A value that means JSON `null`: its `toJson()` answers `null`.
final class NullWriting implements JsonRepresentable {
  const NullWriting();

  @override
  Object? toJson() => null;
}

/// A value whose JSON is [inner], which may be another typed value, a list or a map holding some.
final class Wrapping implements JsonRepresentable {
  const Wrapping(this.inner);

  final Object? inner;

  @override
  Object? toJson() => inner;
}

/// A typed value that answers a new one of itself each time, so that no value is ever met twice.
final class FreshEachTime implements JsonRepresentable {
  const FreshEachTime();

  @override
  Object? toJson() => FreshEachTime();
}

/// One of two typed values that write themselves as each other: [other] is set once both exist.
final class WritingTheOther implements JsonRepresentable {
  late WritingTheOther other;

  @override
  Object? toJson() => other;
}
