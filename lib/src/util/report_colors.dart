// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:gg_console_colors/gg_console_colors.dart';

/// Colors of the DNA report — the problem in [cError], files in [cCmd],
/// what to do in [cAction], what happened in [cDetail].
String cError(Object message) => red(message);

/// Color of a file path or command in the DNA report.
String cCmd(Object message) => blue(message);

/// Color of an instruction in the DNA report.
String cAction(Object message) => yellow(message);

/// Color of a step that was carried out — the details a reader skims past
/// on the way to the instruction.
String cDetail(Object message) => darkGray(message);
