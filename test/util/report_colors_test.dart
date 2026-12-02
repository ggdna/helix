// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:gg_console_colors/gg_console_colors.dart' show ggColorsEnabled;
import 'package:helix/src/util/report_colors.dart';
import 'package:test/test.dart';

void main() {
  group('report colors', () {
    // The color library silences itself when the environment asks for it
    // (NO_COLOR, TERM=dumb) — a test runner is such an environment. Force
    // the colors on, so the four roles can be told apart here.
    setUp(() => ggColorsEnabled = true);
    tearDown(() => ggColorsEnabled = null);

    test('are four distinct roles', () {
      const message = 'x';
      final colored = {
        cError(message),
        cCmd(message),
        cAction(message),
        cDetail(message),
      };
      expect(colored, hasLength(4));
      for (final text in colored) {
        expect(text, contains(message));
        expect(text, isNot(message), reason: 'nothing was colored');
      }
    });
  });
}
