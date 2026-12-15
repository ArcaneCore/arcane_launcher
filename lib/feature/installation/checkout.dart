import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:path/path.dart' as p;

class InstallSource {
  const InstallSource(this.url, this.branch);
  final String url, branch;
  static const official =
      'https://github.com/azerothcore/azerothcore-wotlk.git';

  void validate() {
    final uri = Uri.tryParse(url);
    if (p.isAbsolute(url)) {
      if (!Directory(PortablePaths.absolute(url)).existsSync()) {
        throw StateError('Select an existing local Git repository.');
      }
    } else if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        url.contains(RegExp(r'[\s\\]'))) {
      throw const FormatException(
        'Use an HTTPS Git URL without credentials or a local repository.',
      );
    }
    validateBranch(branch);
  }

  static void validateBranch(String branch) {
    if (!RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_./-]*$').hasMatch(branch) ||
        branch.contains('..') ||
        branch
            .split('/')
            .any(
              (s) =>
                  s.isEmpty ||
                  s.startsWith('.') ||
                  s.endsWith('.') ||
                  s.endsWith('.lock'),
            )) {
      throw const FormatException('Enter a valid Git branch.');
    }
  }

  /// Interrupted checkouts never become code/.
  Future<void> clone(
    TaskContext ctx,
    String git,
    PortablePaths root,
    String target,
  ) async {
    validate();
    final temp = root.inside(
      '.arcane/checkout/${ctx.task.id}/${p.basename(target)}',
    );
    Directory(p.dirname(temp)).createSync(recursive: true);
    ctx.step('Cloning $target · $branch');
    await runTool(
      ctx,
      git,
      [
        '-c',
        'core.hooksPath=NUL',
        '-c',
        'protocol.ext.allow=never',
        'clone',
        if (p.isAbsolute(url)) '--no-hardlinks' else '--no-local',
        '--single-branch',
        '--branch',
        branch,
        '--',
        p.isAbsolute(url) ? PortablePaths.absolute(url) : url,
        temp,
      ],
      directory: root.root,
      environment: const {
        'GIT_TERMINAL_PROMPT': '0',
        'GCM_INTERACTIVE': 'Never',
      },
      timeout: const Duration(hours: 1),
      streamLog: true,
    );
    ctx.check();
    final dest = Directory(root.inside(target));
    if (dest.existsSync()) {
      throw StateError('Directory already exists · $target');
    }
    dest.parent.createSync(recursive: true);
    Directory(temp).renameSync(dest.path);
  }
}
