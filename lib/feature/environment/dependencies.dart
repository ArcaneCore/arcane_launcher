import 'package:arcane_launcher/core/task_queue.dart';

enum Component {
  git('Git', '2.x'),
  cmake('CMake', '3.16+ with a Visual Studio generator'),
  msvc('Visual Studio Build Tools', 'MSVC 14.3+, MSBuild and Windows SDK'),
  boost('Boost', '1.78+ · VC143 x64'),
  openssl('OpenSSL', '3.x with legacy provider'),
  mysql('MySQL', '8.x client, server and development files');

  const Component(this.title, this.requirement);
  final String title, requirement;
  Dependency get definition => dependencies[this]!;
}

enum PackageType { zip, inno, visualStudio }

/// Compiled-in v1 catalog. There are no command lines in a definition.
class Package {
  const Package(this.url, this.sha256, this.bytes);
  final String url, sha256;
  final int bytes;
  String get filename => Uri.parse(url).pathSegments.last;
  String get key => taskDigest([url, sha256, 'windows-x64']);
}

class Dependency {
  const Dependency(
    this.component,
    this.version,
    this.package,
    this.files, {
    this.type = PackageType.zip,
    this.folder = '.',
    this.spaceMiB = 512,
  });
  final Component component;
  final String version, folder;
  final Package package;
  final List<String> files;
  final PackageType type;
  final int spaceMiB;
  bool get system => type == PackageType.visualStudio;
  List<Package> get packages => [
    package,
    if (type == PackageType.inno) innoExtract,
  ];
  String get location {
    final parent = component == Component.git || component == Component.cmake
        ? 'tools'
        : 'libraries';
    return '$parent/${component.name}/$version-x64-${package.key.substring(0, 12)}';
  }
}

const innoExtract = Package(
  'https://constexpr.org/innoextract/files/innoextract-1.9/innoextract-1.9-windows.zip',
  '6989342c9b026a00a72a38f23b62a8e6a22cc5de69805cf47d68ac2fec993065',
  520705,
);

const dependencies = {
  Component.git: Dependency(
    Component.git,
    '2.56.1.2',
    Package(
      'https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/MinGit-2.56.1.2-64-bit.zip',
      'e9a9cad9be796c049d2bf709aadb728d85615011675b8e0c67548bda66f30d28',
      52686313,
    ),
    ['cmd/git.exe'],
  ),
  Component.cmake: Dependency(
    Component.cmake,
    '4.3.3',
    Package(
      'https://github.com/Kitware/CMake/releases/download/v4.3.3/cmake-4.3.3-windows-x86_64.zip',
      '935ade9e5e8723583c07f44c5592cea2a1c8f65c56ca7e07b34c025c880e0bd6',
      52967828,
    ),
    ['bin/cmake.exe'],
    folder: 'cmake-4.3.3-windows-x86_64',
  ),
  Component.msvc: Dependency(
    Component.msvc,
    '17.14.46',
    Package(
      'https://download.microsoft.com/download/f3f04bbe-7fdf-4462-9a07-dc3fb104a498/8931e33d-d3b2-4d9b-aa9b-571d83fa39fb/vs_BuildTools.exe',
      'c5d7560fc9ceb3a76a9acc4fa788067d1835fdc6ac07529f35ebce0627d2e712',
      4474888,
    ),
    [
      'MSBuild/Current/Bin/MSBuild.exe',
      'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt',
    ],
    type: PackageType.visualStudio,
    spaceMiB: 16,
  ),
  Component.boost: Dependency(
    Component.boost,
    '1.85.0',
    Package(
      'https://downloads.sourceforge.net/project/boost/boost-binaries/1.85.0/boost_1_85_0-msvc-14.3-64.exe',
      '7b43d7d20f30ce6680f8f6d382ae33b6ed62de14fe78f65edef3f2698d24eb8a',
      207652490,
    ),
    ['boost/version.hpp'],
    type: PackageType.inno,
    folder: 'app',
    spaceMiB: 3072,
  ),
  Component.openssl: Dependency(
    Component.openssl,
    '3.5.10',
    Package(
      'https://download.firedaemon.com/FireDaemon-OpenSSL/openssl-3.5.10.zip',
      '4526dede16e734b270873920ff5c49b3902bdc00c63dd8fb140e76d225553c98',
      43522990,
    ),
    [
      'include/openssl/ssl.h',
      'include/openssl/opensslv.h',
      'bin/libssl-3-x64.dll',
      'bin/libcrypto-3-x64.dll',
    ],
    folder: 'x64',
  ),
  Component.mysql: Dependency(
    Component.mysql,
    '8.4.4',
    Package(
      'https://cdn.mysql.com/archives/mysql-8.4/mysql-8.4.4-winx64.zip',
      'dd7e8646cee0e98a04a7bb3fc44a68632ed56ba4ac55d7693bcdfe09544af930',
      259589246,
    ),
    [
      'include/mysql.h',
      'include/mysql_version.h',
      'lib/libmysql.lib',
      'lib/libmysql.dll',
      'bin/mysql.exe',
      'bin/mysqld.exe',
      'bin/mysqldump.exe',
    ],
    folder: 'mysql-8.4.4-winx64',
    spaceMiB: 1536,
  ),
};
