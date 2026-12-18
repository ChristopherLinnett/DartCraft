import 'dart:convert';

import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_value.dart';

import 'recorded_engine.dart';

/// What [read] makes of the reply line [line]: what the engine answered, as the slices hold it.
R parse<R extends Object>(DocumentRead<R> read, String line) => read.parse(
  ReplyValue(read.tool, jsonDecode(textOf(asBridgeAnswers(read.tool, line)))),
);
