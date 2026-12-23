// What a value the parent's surface describes is read through. The generated views of the described
// replies (`../generated/read_replies.dart`) hand their fields out as these, so a field the surface
// comes to describe as another kind of value no longer compiles where it is read.

import 'reply_value.dart';

/// A number of a reply. The surface does not say whether it is whole, so its reader does.
extension type const ReplyNumber(ReplyValue reply) {
  /// The number, which must be a whole one.
  int get integer => reply.integer;

  /// The number.
  double get number => reply.number;

  /// The number as the reply writes it, for whoever takes any JSON there: read by this name, it
  /// reads as well once the surface describes the value as of several kinds.
  Object? get json => reply.json;
}

/// An object of a reply: what every generated view of one is.
///
/// Its fields are read through the getters of its own view. Neither it nor a list of such objects
/// hands the value itself out, so the one way to read a field by a name written by hand is
/// [undescribed], and a test refuses it for a field the surface describes.
extension type const ReplyObject(ReplyValue _reply) {
  /// The field [key], which the surface does not describe, or `null` when the object does not hold
  /// it.
  ReplyValue? undescribed(String key) => _reply.optional(key);

  /// The object as JSON, frozen so that the state that holds it cannot change.
  Object? get json => _reply.json;
}

/// A list of a reply, each item of which is read as a [T].
final class ReplyList<T> {
  /// The list [_reply], whose items [_item] reads.
  const ReplyList(this._reply, this._item);

  final ReplyValue _reply;

  final T Function(ReplyValue item) _item;

  /// What [read] makes of each item, in order.
  List<R> each<R>(R Function(T item) read) =>
      _reply.each((ReplyValue item) => read(_item(item)));

  /// What [read] makes of each item of a list that must hold [count], or the refusal of one of any
  /// other length as not [expected].
  List<R> exactly<R>(int count, R Function(T item) read, String expected) =>
      _reply.exactly(count, (ReplyValue item) => read(_item(item)), expected);
}

/// An object of a reply keyed by ids, each entry of which is read as a [T].
final class ReplyEntries<T> {
  /// The object [_reply], whose entries [_entry] reads.
  const ReplyEntries(this._reply, this._entry);

  final ReplyValue _reply;

  final T Function(ReplyValue entry) _entry;

  /// What [read] makes of each entry, by its id.
  Map<int, R> byId<R>(R Function(T entry) read) =>
      _reply.byId((ReplyValue entry) => read(_entry(entry)));
}

/// A field a reply may leave out, read as a [T] where the reply holds it.
final class ReplyOptional<T> {
  /// The field [_reply], which [_read] reads.
  const ReplyOptional(this._reply, this._read);

  final ReplyValue _reply;

  final T Function(ReplyValue value) _read;

  /// The field, or `null` when the reply leaves it out.
  T? get orNull => _reply.isAbsent ? null : _read(_reply);

  /// The field of a reply that must hold it, for whoever knows that it does: where the reply leaves
  /// it out, reading it is refused by its name.
  T get orRefused => _read(_reply);
}
