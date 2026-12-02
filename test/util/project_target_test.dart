// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:helix/src/util/project_target.dart';
import 'package:helix/src/util/dna_fs.dart';
import 'package:helix/src/util/report_colors.dart';
import 'package:test/test.dart';

import '../helpers/matchers.dart';

void main() {
  /// A project in `/repo` with a `lib/src` folder, in either ecosystem.
  MemoryDnaHost repository({String manifest = 'pubspec.yaml'}) => MemoryDnaHost(
    files: {
      '/repo/.git/HEAD': 'ref: refs/heads/main',
      '/repo/$manifest': '',
      '/repo/lib/src/a.dart': '',
    },
  );

  group('resolveProject', () {
    test('resolves the project root and reports the move', () {
      final moved = <String>[];
      expect(
        resolveProject(
          repository(),
          null,
          '/repo/lib/src',
          workspace: false,
          onMoved: moved.add,
        ),
        '/repo',
      );
      expect(moved, ['/repo']);
    });

    test('refuses a resolved folder that is no project', () {
      expect(
        () => resolveProject(repository(), null, '/ws', workspace: false),
        throwsExceptionContaining('No pubspec.yaml and no package.json'),
      );
    });

    test('refuses an explicit target that is no project', () {
      expect(
        () => resolveProject(repository(), '/ws', '/repo', workspace: false),
        throwsExceptionContaining('No pubspec.yaml and no package.json'),
      );
    });

    test('takes a bare workspace as it is', () {
      expect(
        resolveProject(MemoryDnaHost(), r'C:\ws', '.', workspace: true),
        'C:/ws',
      );
    });
  });

  group('requireProject', () {
    test('passes a project in a repository, in either ecosystem', () {
      expect(() => requireProject(repository(), '/repo'), returnsNormally);
      expect(
        () => requireProject(repository(manifest: 'package.json'), '/repo'),
        returnsNormally,
      );
    });

    test('passes a package below the repository root', () {
      final host = repository()..writeString('/repo/pkg/pubspec.yaml', '');
      expect(() => requireProject(host, '/repo/pkg'), returnsNormally);
    });

    test('refuses a folder without a manifest, naming --target', () {
      // The manifest comes first: a workspace lacks the repository too.
      final host = MemoryDnaHost(files: {'/ws/.ocean/a/pubspec.yaml': ''});
      expect(
        () => requireProject(host, '/ws'),
        throwsExceptionContaining(
          allOf(
            contains('No pubspec.yaml and no package.json in /ws.'),
            contains('--target <project>'),
          ),
        ),
      );
    });

    test('refuses a project outside a repository, naming git init', () {
      final host = MemoryDnaHost(files: {'/p/package.json': '{}'});
      expect(
        () => requireProject(host, '/p'),
        throwsExceptionContaining(
          allOf(
            contains('/p lies in no git repository.'),
            contains('git init -b main'),
          ),
        ),
      );
    });

    test('shows the resolved path of a symlinked folder', () {
      final host = MemoryDnaHost(
        files: {'/real/other.txt': ''},
        links: {'/link': '/real'},
      );
      expect(
        () => requireProject(host, '/link'),
        throwsExceptionContaining(
          'No pubspec.yaml and no package.json in /real.',
        ),
      );
    });
  });

  group('describeProjectRoot', () {
    test('names the root the command moved to, the path as a file', () {
      expect(
        describeProjectRoot('/repo'),
        '${cDetail('Running in the project root')} ${cCmd('/repo')}',
      );
    });
  });

  group('targetDefaultHelp', () {
    test('describes the walk to the nearest manifest', () {
      expect(targetDefaultHelp, contains('nearest folder'));
      expect(targetDefaultHelp, contains('pubspec.yaml or package.json'));
    });
  });
}
