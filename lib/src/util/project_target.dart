// @license
// Copyright (c) ggsuite
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import '../util/dna_fs.dart';
import '../util/git_root.dart';
import '../util/report_colors.dart';

/// The project a command works on: the [resolveTarget] of [target] and
/// [workingDir], checked with [requireProject] — unless [workspace], a
/// bare `.ocean` workspace has neither a manifest nor a repository by
/// design. [onMoved] receives the root when it is not [workingDir].
String resolveProject(
  DnaHost host,
  String? target,
  String workingDir, {
  required bool workspace,
  void Function(String root)? onMoved,
}) {
  final root = resolveTarget(host, target, workingDir, onMoved: onMoved);
  if (!workspace) requireProject(host, root);
  return root;
}

// .............................................................................
/// Throws when [root] is no project the commands can work on: a folder
/// without a `pubspec.yaml` or `package.json` declares no DNA layers, and
/// one outside a git repository cannot take the commit of what the engine
/// generates — which is what used to leave a `dna/_generated.json` behind
/// in a bare workspace folder.
void requireProject(DnaHost host, String root) {
  if (!hasManifest(host, root)) {
    throw Exception(
      '${cError('No pubspec.yaml and no package.json in '
      '${host.realPath(root)}.')} '
      '${cAction('Run this in a project folder, or name one with')} '
      '${cCmd('--target <project>')}${cAction('.')}',
    );
  }
  if (findGitRoot(host, root) == null) {
    throw Exception(
      '${cError('${host.realPath(root)} lies in no git repository.')} '
      '${cAction('The generated files are committed — run')} '
      '${cCmd('git init -b main')} ${cAction('first.')}',
    );
  }
}

// .............................................................................
/// Tells the user that a command left the current folder for the root of
/// its project — `gg dna build` from `lib/src` builds the project.
String describeProjectRoot(String root) =>
    '${cDetail('Running in the project root')} ${cCmd(root)}';

/// Help text of the `--target` option the commands share.
const String targetDefaultHelp =
    'Defaults to the nearest folder with a pubspec.yaml or package.json, '
    'up to the root of the repository the current folder lies in.';
