// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:convert';

import 'package:args/command_runner.dart';
import 'package:helix/helix.dart' show cAction, cCmd, cDetail, cError;
import 'package:helix/src/commands/add.dart';
import 'package:helix/src/commands/init.dart';
import 'package:helix/src/util/project_target.dart' show describeProjectRoot;
import 'package:helix/src/util/dna_config.dart';
import 'package:helix/src/util/dna_fs.dart';
import 'package:helix/src/util/dna_layout.dart';
import 'package:helix/src/util/process_run.dart';
import 'package:helix/src/util/text_prompt.dart';
import 'package:test/test.dart';

import '../helpers/matchers.dart';

void main() {
  const root = '/p';
  const dartProject = 'name: x\ndev_dependencies:\n  test: ^1.31.2\n';
  const gitUrl = 'https://github.com/ggdna/dna_guides.git';

  final messages = <String>[];
  final commands = <String>[];

  /// The builds `add` triggered: one entry per call, with its target.
  final builds = <String?>[];

  /// The `workspace` flag each triggered build received, in call order.
  final buildWorkspaceFlags = <bool>[];

  /// The `quiet` flag each triggered build received, in call order.
  final buildQuietFlags = <bool>[];

  setUp(() {
    messages.clear();
    commands.clear();
    builds.clear();
    buildWorkspaceFlags.clear();
    buildQuietFlags.clear();
  });

  ProcessRun fakeRun({int exitCode = 0, String stderr = ''}) =>
      (
        String executable,
        List<String> args, {
        required String workingDirectory,
      }) async {
        commands.add('$executable ${args.join(' ')}');
        return ProcessRunResult(exitCode: exitCode, stderr: stderr);
      };

  Future<void> runAdd(
    MemoryDnaHost host,
    List<String> args, {
    ProcessRun? processRun,
    Object? buildThrows,
    String? workingDir,
    TextPrompt? textPrompt,
  }) async {
    final runner = CommandRunner<dynamic>('test', 'test')
      ..addCommand(
        Add(
          ggLog: messages.add,
          host: host,
          textPrompt: textPrompt,
          workingDir: workingDir ?? '.',
          processRun: processRun ?? fakeRun(),
          dnaTest:
              ({
                String? targetRoot,
                DnaHost? host,
                String? baseDnaRoot,
                void Function(String message)? log,
                bool workspace = false,
                bool quiet = false,
              }) async {
                builds.add(targetRoot);
                buildWorkspaceFlags.add(workspace);
                buildQuietFlags.add(quiet);
                log?.call('+ instantiated LICENSE');
                if (buildThrows != null) throw buildThrows;
              },
        ),
      );
    // Started from [workingDir], `add` finds its folder itself.
    await runner.run([
      'add',
      ...args,
      if (workingDir == null) ...['--target', root],
    ]);
  }

  /// A project with a DNA config, as `helix init` leaves it, in a
  /// [repository] unless said otherwise.
  ///
  /// [installed] fakes what the package manager would have left behind: the
  /// packages are locatable in both ecosystems and carry a `dna/_dna.json`
  /// with [role] — that is what `helix add` checks after installing.
  MemoryDnaHost project({
    String? pubspec = dartProject,
    String? packageJson,
    String? config,
    String? pnpmLock,
    List<String> installed = const [],
    String role = 'dna',
    bool shipsDnaConfig = true,
    bool repository = true,
  }) {
    final packageConfig = jsonEncode({
      'packages': [
        for (final name in installed)
          {'name': name, 'rootUri': '../../cache/$name'},
      ],
    });
    return MemoryDnaHost(
      files: {
        if (repository) '$root/.git/HEAD': 'ref: refs/heads/main',
        '$root/pubspec.yaml': ?pubspec,
        '$root/package.json': ?packageJson,
        '$root/pnpm-lock.yaml': ?pnpmLock,
        '$root/$dnaConfigPath': config ?? dnaConfigSkeleton([]),
        if (installed.isNotEmpty)
          '$root/.dart_tool/package_config.json': packageConfig,
        for (final name in installed) ...{
          // A file below the folder is what makes it exist in memory.
          '/cache/$name/README.md': '# $name',
          '$root/node_modules/$name/README.md': '# $name',
          if (shipsDnaConfig) ...{
            '/cache/$name/$dnaConfigPath': '{"version": 1, "role": "$role"}',
            '$root/node_modules/$name/$dnaConfigPath':
                '{"version": 1, "role": "$role"}',
          },
        },
      },
    );
  }

  /// A project with dna_dart installed — both copies of it mark
  /// `dnaCopyrightHolder` for the projects below.
  MemoryDnaHost requiringCopyright() {
    final host = project(installed: ['dna_dart']);
    for (final copy in ['/cache/dna_dart', '$root/node_modules/dna_dart']) {
      host.writeString(
        '$copy/$dnaConfigPath',
        '{"version": $dnaMustOverrideFormatVersion, '
            '"mustOverride": {"dnaCopyrightHolder": true}}',
      );
    }
    return host;
  }

  List<String> layersOf(MemoryDnaHost host) =>
      readDnaConfig(host, root).config.layers;

  group('Add', () {
    test('defaults to the real file system and package managers', () {
      final command = Add(ggLog: messages.add);
      expect(command.name, 'add');
      expect(
        command.description,
        'Adds a DNA layer — a package name or a git URL',
      );
      expect(command.argParser.options, contains('target'));
    });

    group('the build at the end', () {
      test('builds the DNA that was just added', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart']);
        expect(builds, [root]);
        // The engine report reaches the user.
        expect(messages.last, '+ instantiated LICENSE');
      });

      test('asks for what the new layer requires, then builds', () async {
        final host = requiringCopyright();
        final asked = <String>[];
        await runAdd(
          host,
          ['dna_dart'],
          textPrompt: ({required String prompt, String? defaultValue}) async {
            asked.add(prompt);
            expect(builds, isEmpty, reason: 'asked before the build');
            return 'Acme';
          },
        );
        expect(asked, ['dnaCopyrightHolder (required by dna-dart)']);
        expect(
          host.readString('$root/dna/_vars.json'),
          contains('"dnaCopyrightHolder": "Acme"'),
        );
        expect(builds, [root]);
      });

      test('asks nothing for a --workspace build', () async {
        final host = requiringCopyright();
        await runAdd(
          host,
          ['dna_dart', '--workspace'],
          textPrompt: ({required String prompt, String? defaultValue}) =>
              fail('a workspace is exempt'),
        );
        expect(host.existsFile('$root/dna/_vars.json'), isFalse);
      });

      test('defaults --workspace to false', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart']);
        expect(buildWorkspaceFlags, [false]);
      });

      test('passes --workspace through to the build', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart', '--workspace']);
        expect(buildWorkspaceFlags, [true]);
      });

      test('defaults --quiet to false', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart']);
        expect(buildQuietFlags, [false]);
      });

      test('passes --quiet through to the build', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart', '--quiet']);
        expect(buildQuietFlags, [true]);
      });

      test('builds the current folder when no target is given', () async {
        // Seeded at the working folder instead of below /p, because that is
        // what `--target` defaults to.
        final host = MemoryDnaHost(
          files: {
            '.git/HEAD': 'ref: refs/heads/main',
            'pubspec.yaml': dartProject,
            dnaConfigPath: dnaConfigSkeleton([]),
            '.dart_tool/package_config.json':
                '{"packages": [{"name": "dna_dart", '
                '"rootUri": "file:///cache/dna_dart"}]}',
            '/cache/dna_dart/README.md': '# dna_dart',
            '/cache/dna_dart/$dnaConfigPath': '{"version": 1, "role": "dna"}',
          },
        );
        final runner = CommandRunner<dynamic>('test', 'test')
          ..addCommand(
            Add(
              ggLog: messages.add,
              host: host,
              processRun: fakeRun(),
              dnaTest: ({
                String? targetRoot,
                DnaHost? host,
                String? baseDnaRoot,
                void Function(String message)? log,
                bool workspace = false,
                bool quiet = false,
              }) async => builds.add(targetRoot),
            ),
          );
        await runner.run(['add', 'dna_dart']);
        // `null` means »the current folder«, as the placed test passes it.
        expect(builds, [null]);
      });

      test('works in the repository root when started below it', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart'], workingDir: '$root/lib/src');
        expect(commands, ['dart pub add dev:dna_dart']);
        expect(layersOf(host), ['dna_dart']);
        expect(builds, [root]);
        expect(messages.first, describeProjectRoot(root));
      });

      test('does not report the repository root with --quiet', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, [
          'dna_dart',
          '--quiet',
        ], workingDir: '$root/lib/src');
        expect(builds, [root]);
        expect(messages, isNot(contains(describeProjectRoot(root))));
      });

      test(
        'refuses a project outside a repository before installing',
        () async {
          final host = project(installed: ['dna_dart'], repository: false);
          await expectLater(
            () => runAdd(host, ['dna_dart']),
            throwsExceptionContaining('$root lies in no git repository.'),
          );
          expect(commands, isEmpty);
          expect(builds, isEmpty);
        },
      );

      test(
        'adds to a workspace without a repository with --workspace',
        () async {
          final host = project(installed: ['dna_dart'], repository: false);
          await runAdd(host, ['dna_dart', '--workspace']);
          expect(builds, [root]);
        },
      );

      test('builds even when nothing changed', () async {
        final host = project(
          pubspec: 'name: x\ndev_dependencies:\n  dna_dart: ^1.0.0\n',
          config: dnaConfigSkeleton(['dna_dart']),
          installed: ['dna_dart'],
        );
        await runAdd(host, ['dna_dart']);
        expect(commands, isEmpty);
        expect(builds, [root]);
      });

      test('reports a failing build', () async {
        final host = project(installed: ['dna_dart']);
        await expectLater(
          () => runAdd(host, [
            'dna_dart',
          ], buildThrows: Exception('LICENSE is missing')),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              contains('LICENSE is missing'),
            ),
          ),
        );
        // The layer was added before the build ran.
        expect(layersOf(host), ['dna_dart']);
      });

      test('does not build when the add was refused', () async {
        final host = project(installed: ['dna_dart'], shipsDnaConfig: false);
        await expectLater(() => runAdd(host, ['dna_dart']), throwsA(anything));
        expect(builds, isEmpty);
      });
    });

    group('pub packages', () {
      test('adds the dev dependency and the layer', () async {
        final host = project(installed: ['dna_dart']);
        await runAdd(host, ['dna_dart']);
        expect(commands, ['dart pub add dev:dna_dart']);
        expect(layersOf(host), ['dna_dart']);
        expect(messages, contains(cDetail('✓ dart pub add dev:dna_dart')));
        expect(
          messages,
          contains(cDetail('✓ Added layer "dna_dart" to $dnaConfigPath')),
        );
      });

      test('appends to the layers that are already there', () async {
        final host = project(
          config: dnaConfigSkeleton(['dna_guides']),
          installed: ['dna_dart'],
        );
        await runAdd(host, ['dna_dart']);
        // The last layer wins, so a new one goes to the end.
        expect(layersOf(host), ['dna_guides', 'dna_dart']);
      });

      test('uses flutter pub in a Flutter project', () async {
        final host = project(
          installed: ['dna_dart'],
          pubspec: 'name: x\ndependencies:\n  flutter:\n    sdk: flutter\n',
        );
        await runAdd(host, ['dna_dart']);
        expect(commands, ['flutter pub add dev:dna_dart']);
      });

      test('keeps a dependency that is already declared', () async {
        final host = project(
          installed: ['dna_dart'],
          pubspec: 'name: x\ndev_dependencies:\n  dna_dart: ^1.0.0\n',
        );
        await runAdd(host, ['dna_dart']);
        expect(commands, isEmpty);
        expect(
          messages,
          contains(cDetail('✓ Kept existing dev dependency dna_dart')),
        );
        // The layer is still added — that is the point of the command.
        expect(layersOf(host), ['dna_dart']);
      });

      test('keeps a layer that is already listed', () async {
        final host = project(
          config: dnaConfigSkeleton(['dna_dart']),
          installed: ['dna_dart'],
        );
        await runAdd(host, ['dna_dart']);
        expect(commands, ['dart pub add dev:dna_dart']);
        expect(layersOf(host), ['dna_dart']);
        expect(
          messages,
          contains(
            cDetail('✓ Kept existing layer "dna_dart" in $dnaConfigPath'),
          ),
        );
      });
    });

    group('npm packages', () {
      test('adds a scoped name with the projects package manager', () async {
        final host = project(
          pubspec: null,
          packageJson: '{}',
          pnpmLock: '',
          installed: ['@ggdna/dna-guides'],
        );
        await runAdd(host, ['@ggdna/dna-guides']);
        expect(commands, ['pnpm add -D @ggdna/dna-guides']);
        expect(layersOf(host), ['@ggdna/dna-guides']);
      });

      test('a dashed name goes to node even in a hybrid project', () async {
        final host = project(packageJson: '{}', installed: ['dna-ts']);
        await runAdd(host, ['dna-ts']);
        expect(commands, ['npm install -D dna-ts']);
      });

      test('a pub-shaped name goes to pub in a hybrid project', () async {
        final host = project(packageJson: '{}', installed: ['dna_dart']);
        await runAdd(host, ['dna_dart']);
        expect(commands, ['dart pub add dev:dna_dart']);
      });

      test('rejects an npm name without a package.json', () async {
        final host = project();
        await expectLater(
          () => runAdd(host, ['@ggdna/dna-guides']),
          throwsA(
            isA<UsageException>().having(
              (e) => e.message,
              'message',
              allOf(contains('npm package name'), contains('package.json')),
            ),
          ),
        );
        expect(commands, isEmpty);
      });

      test('keeps a node dependency that is already declared', () async {
        final host = project(
          installed: ['dna-ts'],
          pubspec: null,
          packageJson: '{"devDependencies": {"dna-ts": "^1.0.0"}}',
        );
        await runAdd(host, ['dna-ts']);
        expect(commands, isEmpty);
        expect(layersOf(host), ['dna-ts']);
      });
    });

    group('git targets', () {
      test('adds a pub git dependency under the repository name', () async {
        final host = project(installed: ['dna_guides']);
        await runAdd(host, [gitUrl]);
        expect(commands, ['dart pub add dev:dna_guides@{git: $gitUrl}']);
        expect(layersOf(host), ['dna_guides']);
      });

      test('adds a node git dependency with a git+ protocol', () async {
        final host = project(
          pubspec: null,
          packageJson: '{}',
          installed: ['dna_guides'],
        );
        await runAdd(host, ['git@github.com:ggdna/dna_guides.git']);
        expect(commands, [
          'npm install -D git+ssh://git@github.com/ggdna/dna_guides.git',
        ]);
        expect(layersOf(host), ['dna_guides']);
      });

      test('uses the name the package manager declared', () async {
        // npm writes the name from the repository's own package.json —
        // `dna_guides.git` lands as `@ggdna/dna-guides`, and that is the
        // name the engine resolves a layer by.
        final host = project(
          pubspec: null,
          packageJson: '{}',
          installed: ['@ggdna/dna-guides'],
        );
        await runAdd(
          host,
          [gitUrl],
          processRun: (executable, args, {required workingDirectory}) async {
            commands.add('$executable ${args.join(' ')}');
            host.writeString(
              '$root/package.json',
              '{"devDependencies": {"@ggdna/dna-guides": "github:o/r"}}',
            );
            return const ProcessRunResult(exitCode: 0);
          },
        );
        expect(layersOf(host), ['@ggdna/dna-guides']);
        expect(
          messages,
          contains(cDetail('$gitUrl is declared as @ggdna/dna-guides')),
        );
      });

      test('adds the git dependency even when the name is declared', () async {
        // The declared name may point somewhere else — a git target always
        // runs, and the package manager decides what to do with it.
        final host = project(
          installed: ['dna_guides'],
          pubspec: null,
          packageJson: '{"devDependencies": {"dna_guides": "^1.0.0"}}',
        );
        await runAdd(host, [gitUrl]);
        expect(commands, ['npm install -D git+$gitUrl']);
      });
    });

    group('failures', () {
      test('requires a dna config and names how to get one', () async {
        final host = MemoryDnaHost(files: {'$root/pubspec.yaml': dartProject});
        await expectLater(
          () => runAdd(host, ['dna_dart']),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              allOf(
                contains(cError('Not initialized.')),
                contains(cAction('Run')),
                contains(cCmd('gg dna init')),
                contains(cAction('first.')),
                // A state to fix, not a usage error: no usage block.
                isNot(contains('Usage:')),
              ),
            ),
          ),
        );
        expect(commands, isEmpty);
        expect(builds, isEmpty);
      });

      test('requires a manifest', () async {
        final host = project(pubspec: null);
        await expectLater(
          () => runAdd(host, ['dna_dart']),
          throwsExceptionContaining(
            allOf(
              contains('No pubspec.yaml and no package.json in $root.'),
              contains(cCmd('--target <project>')),
              isNot(contains('Usage:')),
            ),
          ),
        );
        expect(commands, isEmpty);
      });

      test('requires a manifest of a workspace too', () async {
        final host = project(pubspec: null, repository: false);
        await expectLater(
          () => runAdd(host, ['dna_dart', '--workspace']),
          throwsExceptionContaining(
            allOf(
              contains(cError('No pubspec.yaml and no package.json.')),
              contains(cCmd('gg dna init')),
              isNot(contains('Usage:')),
            ),
          ),
        );
      });

      test('requires a target to add', () async {
        await expectLater(
          () => runAdd(project(), []),
          throwsA(
            isA<UsageException>().having(
              (e) => e.message,
              'message',
              contains('Pass the DNA to add'),
            ),
          ),
        );
      });

      test('adds one DNA at a time', () async {
        await expectLater(
          () => runAdd(project(), ['dna_guides', 'dna_dart']),
          throwsA(
            isA<UsageException>().having(
              (e) => e.message,
              'message',
              contains('one DNA at a time'),
            ),
          ),
        );
      });

      test('reports an empty target', () async {
        await expectLater(
          () => runAdd(project(), ['  ']),
          throwsA(
            isA<UsageException>().having(
              (e) => e.message,
              'message',
              contains('Nothing to add'),
            ),
          ),
        );
      });

      test('does not touch the config when the install fails', () async {
        final host = project(installed: ['dna_dart']);
        await expectLater(
          () => runAdd(host, [
            'dna_dart',
          ], processRun: fakeRun(exitCode: 66, stderr: 'no such package')),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              allOf(
                contains('dart pub add dev:dna_dart failed'),
                contains('no such package'),
                // The package manager already said everything.
                isNot(contains('Usage:')),
              ),
            ),
          ),
        );
        expect(layersOf(host), isEmpty);
      });

      test('complains when the package ships no DNA', () async {
        final host = project(installed: ['dna_dart'], shipsDnaConfig: false);
        await expectLater(
          () => runAdd(host, ['dna_dart']),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              allOf(
                contains('dna_dart does not ship a DNA'),
                contains('has no $dnaConfigPath'),
                contains('Nothing was added to $dnaConfigPath'),
              ),
            ),
          ),
        );
        // The dependency was installed, the config stays untouched.
        expect(commands, ['dart pub add dev:dna_dart']);
        expect(layersOf(host), isEmpty);
      });

      test('a retired role does not stop the add', () async {
        // "role" is gone: a config is all it takes to be a layer.
        final host = project(installed: ['dna_dart'], role: 'project');
        await runAdd(host, ['dna_dart']);
        expect(layersOf(host), ['dna_dart']);
      });

      test('complains when a git repo ships no DNA, naming the url', () async {
        final host = project(
          pubspec: null,
          packageJson: '{}',
          installed: ['dna_guides'],
          shipsDnaConfig: false,
        );
        await expectLater(
          () => runAdd(host, [gitUrl]),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              contains('$gitUrl does not ship a DNA'),
            ),
          ),
        );
        expect(layersOf(host), isEmpty);
      });

      test('complains when the installed package is not found', () async {
        // Nothing was installed — the fake package manager only reported
        // success.
        final host = project();
        await expectLater(
          () => runAdd(host, ['dna_dart']),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              allOf(
                contains('cannot be found'),
                contains('Nothing was added to $dnaConfigPath'),
              ),
            ),
          ),
        );
        expect(layersOf(host), isEmpty);
      });

      test('reports a broken config before installing anything', () async {
        final host = project(config: '{"version": 99}');
        await expectLater(
          () => runAdd(host, ['dna_dart']),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'toString',
              allOf(
                contains('format version 99 is not supported'),
                // Readable: no mangled »Format« prefix from the runner.
                isNot(startsWith('FormatException')),
              ),
            ),
          ),
        );
        expect(commands, isEmpty);
      });
    });
  });
}
