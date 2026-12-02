// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:test/test.dart';

/// Matches a thrown [Exception] whose message matches [message]: a
/// substring it contains, or a matcher such as `allOf(...)`. The colors
/// around the parts of a message are what `contains` looks past.
Matcher throwsExceptionContaining(Object message) => throwsA(
  isA<Exception>().having(
    (e) => e.toString(),
    'message',
    message is String ? contains(message) : message,
  ),
);
