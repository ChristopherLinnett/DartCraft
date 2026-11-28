import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

import 'workbench.dart';

/// The folder of the built parent of the pinned commit, found as the gate finds it for the generator.
///
/// A test asks inside its body: where no folder of built parents is named the one reader of the pin refuses
/// by name, which is how a test that needs the parent fails on a machine that has not built it, and what
/// the hosted run, which has none, must never reach.
Directory builtParent() =>
    Parent.read(workspaceRoot).built(Platform.environment);
