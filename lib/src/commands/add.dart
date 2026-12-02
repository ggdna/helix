// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:args/command_runner.dart';
import 'package:gg_log/gg_log.dart';

import '../engine/ask_must_overrides.dart';
import '../engine/run_dna_test.dart';
import '../util/add_target.dart';
import '../util/dna_config.dart';
import '../util/dna_config_edit.dart';
import '../util/dna_fs.dart';
import '../util/dna_fs_io.dart';
import '../util/git_root.dart';
import '../util/layer_graph.dart';
import '../util/package_managers.dart';
import '../util/package_resolution.dart';
import '../util/plain_errors.dart';
import '../util/process_run.dart';
import '../util/process_run_io.dart';
import '../util/select_prompt_io.dart';
import '../util/text_prompt.dart';
import '../util/project_target.dart';

/// Adds a DNA layer to a project: the package or git reference becomes a
/// dev dependency, and its name becomes the last entry of `layers` in
/// `dna/_dna.json`.
class Add extends Command<dynamic> {
  /// Constructor. [host], [processRun], [dnaTest] and [textPrompt] are
  /// the injectable seams to the file system, to the package managers, to
  /// the engine and to the user; `workingDir` is the folder the repository
  /// root is searched from, the current one by default.
  Add({
    required this.ggLog,
    DnaHost? host,
    ProcessRun? processRun,
    DnaTestRunner? dnaTest,
    TextPrompt? textPrompt,
    this._workingDir = '.',
  }) : _host = host ?? IoDnaHost(),
       _processRun = processRun ?? ioProcessRun,
       _dnaTest = dnaTest ?? runDnaTest,
       _textPrompt = textPrompt ?? stdinTextPrompt() {
    argParser.addOption(
      'target',
      abbr: 't',
      help: 'The project folder to add the DNA to. $targetDefaultHelp',
    );
    argParser.addFlag(
      'workspace',
      help:
          'Only instantiate .claude/ and CLAUDE.md — for a bare .ocean '
          'ticket workspace, not a package of its own.',
      defaultsTo: false,
      negatable: false,
    );
    argParser.addFlag(
      'quiet',
      help:
          'Do not report the instantiated files and a failed automatic '
          'commit — for a caller that prints its own summary.',
      defaultsTo: false,
      negatable: false,
    );
  }

  /// The log function.
  final GgLog ggLog;

  final DnaHost _host;

  final ProcessRun _processRun;

  final DnaTestRunner _dnaTest;

  final TextPrompt _textPrompt;

  final String _workingDir;

  @override
  final name = 'add';

  @override
  final description = 'Adds a DNA layer — a package name or a git URL';

  // ...........................................................................
  @override
  Future<void> run() => withPlainFormatErrors(_add);

  // ...........................................................................
  Future<void> _add() async {
    final root = _root();
    final target = _target();

    // Read the config before anything is installed: without it there is no
    // place for the layer, and `helix init` is what creates it. A broken
    // config reports itself here rather than after a download.
    if (!_host.existsFile('$root/$dnaConfigPath')) {
      // Not a usage error but a state to fix, so it is reported without
      // the usage block. Colors are concatenated, never nested: a cCmd
      // inside a cAction resets the yellow and the rest loses it.
      throw Exception(
        '${cError('Not initialized.')} ${cAction('Run')} '
        '${cCmd('gg dna init')} ${cAction('first.')}',
      );
    }
    final layers = readDnaConfig(_host, root).config.layers;

    // Checked after the config, so a fresh folder hears »Not initialized«
    // rather than what it lacks; and before the install, so nothing is
    // half done when the folder is refused. A workspace is exempt.
    final workspace = argResults!['workspace'] as bool;
    if (!workspace) requireProject(_host, root);

    final layer = await _addDependency(root, target);
    _requireDnaPackage(root, target, layer);
    _addLayer(root, layer, layers);

    // The new layer may ask for values only the project can give. A
    // workspace is exempt: its dna/ scaffold is gone after the build.
    if (!workspace) {
      await askMustOverrides(
        host: _host,
        targetRoot: root,
        prompt: _textPrompt,
        ggLog: (m) => ggLog(cDetail(m)),
      );
    }

    // A layer is added to be applied, so the build follows right away —
    // the same run `helix build` performs. `null` is what the placed test
    // passes for »the current folder«.
    await _dnaTest(
      targetRoot: root == '.' ? null : root,
      log: ggLog,
      workspace: workspace,
      quiet: argResults!['quiet'] as bool,
    );
  }

  // ...........................................................................
  String _root() => resolveTarget(
    _host,
    argResults!['target'] as String?,
    _workingDir,
    onMoved: argResults!['quiet'] as bool
        ? null
        : (root) => ggLog(describeProjectRoot(root)),
  );

  // ...........................................................................
  AddTarget _target() {
    final rest = argResults!.rest;
    if (rest.isEmpty) {
      usageException('Pass the DNA to add — a package name or a git URL.');
    }
    if (rest.length > 1) {
      usageException('Add one DNA at a time, got: ${rest.join(', ')}.');
    }
    try {
      return AddTarget.parse(rest.single);
    } on FormatException catch (e) {
      usageException(e.message);
    }
  }

  // ...........................................................................
  /// Installs [target] as a dev dependency in the ecosystem it belongs to:
  /// an npm-only name goes to node, everything else to pub when the project
  /// has a `pubspec.yaml` and to node otherwise. Returns the name the
  /// dependency ended up declared under — the name the layers array needs.
  Future<String> _addDependency(String root, AddTarget target) async {
    final hasPubspec = _host.existsFile('$root/pubspec.yaml');
    final hasPackageJson = _host.existsFile('$root/package.json');

    if (target.isNodeOnlyName && !hasPackageJson) {
      usageException(
        '"${target.name}" is an npm package name, but there is no '
        'package.json in "$root".',
      );
    }
    // Only a --workspace run gets here without a manifest.
    if (!hasManifest(_host, root)) {
      throw Exception(
        '${cError('No pubspec.yaml and no package.json.')} '
        '${cAction('Run')} ${cCmd('gg dna init')} ${cAction('first.')}',
      );
    }

    return hasPubspec && !target.isNodeOnlyName
        ? await _addPubDependency(root, target)
        : await _addNodeDependency(root, target);
  }

  // ...........................................................................
  /// Adds [target] to `dev_dependencies`. `dart pub add` is told the
  /// package name even for a git target — and rejects a name the
  /// repository's pubspec does not carry — so the name is authoritative.
  Future<String> _addPubDependency(String root, AddTarget target) async {
    if (declaresPubDependency(_host, root, target.name)) {
      ggLog(cDetail('✓ Kept existing dev dependency ${target.name}'));
      return target.name;
    }
    final args = target.kind == AddTargetKind.git
        ? ['pub', 'add', target.pubGitDescriptor]
        : pubAddDevArgs(target.name);
    await _run(root, pubExecutable(_host, root), args);
    return target.name;
  }

  // ...........................................................................
  /// Adds [target] to `devDependencies` and returns the name it landed
  /// under.
  ///
  /// A git target is installed by URL, and the package manager writes the
  /// name from the repository's own `package.json`: `dna_guides.git` becomes
  /// `@ggdna/dna-guides`. The layers array needs that name — the engine
  /// looks a layer up under the name a manifest declares, and only a
  /// pnpm lock file would let it fold the two spellings into one identity.
  Future<String> _addNodeDependency(String root, AddTarget target) async {
    if (target.kind == AddTargetKind.package &&
        declaresNodeDependency(_host, root, target.name)) {
      ggLog(cDetail('✓ Kept existing dev dependency ${target.name}'));
      return target.name;
    }
    final before = _nodeDependencyNames(root);
    final manager = detectNodePackageManager(_host, root);
    final spec = target.kind == AddTargetKind.git
        ? target.nodeGitSpec
        : target.name;
    await _run(root, manager.executable, manager.addDevArgs(spec));

    final added = _nodeDependencyNames(root).difference(before);
    if (added.length != 1) return target.name;
    if (added.single != target.name) {
      ggLog(cDetail('${target.raw} is declared as ${added.single}'));
    }
    return added.single;
  }

  // ...........................................................................
  /// Every name `package.json` declares as a dependency.
  Set<String> _nodeDependencyNames(String root) {
    final doc = readPackageJson(_host, root);
    final names = <String>{};
    for (final section in const ['dependencies', 'devDependencies']) {
      final deps = doc?[section];
      if (deps is Map) names.addAll(deps.keys.map((key) => '$key'));
    }
    return names;
  }

  // ...........................................................................
  /// Runs one dependency command. A failure aborts: adding the layer to a
  /// config while the package is not installed would only produce a
  /// failing DNA run later on.
  Future<void> _run(String root, String executable, List<String> args) async {
    final command = '$executable ${args.join(' ')}';
    final result = await _processRun(executable, args, workingDirectory: root);
    if (!result.isSuccess) {
      // What the package manager said is the message; the usage of `add`
      // adds nothing to it.
      throw Exception('${cError('$command failed:')}\n${result.failureOutput}');
    }
    ggLog(cDetail('✓ $command'));
  }

  // ...........................................................................
  /// Insists that what was just installed really is a DNA.
  ///
  /// The dependency is in place at this point, so the layer would be
  /// written next — and a layer that ships no DNA turns every following
  /// DNA run into an error. Reporting it here keeps the config clean and
  /// names the package that has to be fixed.
  void _requireDnaPackage(String root, AddTarget target, String layer) {
    final resolution = PackageResolution.read(_host, root);
    final located = resolution.locate(layer);
    if (located == null) {
      throw FormatException(
        '${target.raw} was installed as "$layer", but it cannot be found '
        'in "$root".\n'
        '  ${resolution.describeFailure(layer)}\n'
        '  Nothing was added to $dnaConfigPath.',
      );
    }
    if (!isDnaPackage(_host, located.root, packageLabel: located.packageName)) {
      throw FormatException(
        '${target.raw} does not ship a DNA: '
        '"${located.packageName}" (${located.root}) has no $dnaConfigPath.'
        '\n  Nothing was added to $dnaConfigPath. Remove the dependency '
        'again if you added it by mistake.',
      );
    }
  }

  // ...........................................................................
  /// Appends [layer] to the `layers` array — the last layer wins, so a
  /// newly added DNA goes to the end. [layers] is what the config declared
  /// before the dependency was installed.
  void _addLayer(String root, String layer, List<String> layers) {
    if (layers.contains(layer)) {
      ggLog(cDetail('✓ Kept existing layer "$layer" in $dnaConfigPath'));
      return;
    }
    final path = '$root/$dnaConfigPath';
    _host.writeString(path, addDnaLayer(_host.readString(path), layer));
    ggLog(cDetail('✓ Added layer "$layer" to $dnaConfigPath'));
  }
}
