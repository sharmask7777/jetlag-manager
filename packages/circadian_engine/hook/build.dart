import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final codeConfig = input.config.code;
    final targetOs = codeConfig.targetOS;
    final targetArch = codeConfig.targetArchitecture;
    final iosSdk = targetOs == OS.iOS ? codeConfig.iOS.targetSdk : null;
    final rustTarget = _resolveRustTarget(targetOs, targetArch, iosSdk);
    final dylibName = _dylibFileName(targetOs);

    final prebuiltDir = Platform.environment['CIRCADIAN_ENGINE_PREBUILT_DIR'];
    if (prebuiltDir != null && prebuiltDir.isNotEmpty) {
      _emitPrebuiltAsset(input, output, prebuiltDir, rustTarget, dylibName);
      return;
    }

    final packageRoot = Directory.fromUri(input.packageRoot);
    final rustRoot = Directory.fromUri(packageRoot.uri.resolve('../circadian_engine_rs/'));
    if (!rustRoot.existsSync()) {
      throw StateError('Missing Rust workspace at ${rustRoot.path}');
    }

    _registerRustDependencies(rustRoot, output);

    final cargoTargetDir = Directory.fromUri(input.outputDirectoryShared.resolve('cargo_target/'))
      ..createSync(recursive: true);

    final env = _buildEnv(codeConfig, rustTarget, cargoTargetDir);

    final result = await Process.run(
      'cargo',
      ['build', '--release', '-p', 'ce-ffi', '--target', rustTarget],
      workingDirectory: rustRoot.path,
      environment: env,
    );

    if (result.exitCode != 0) {
      throw ProcessException(
        'cargo',
        ['build', '--release', '-p', 'ce-ffi', '--target', rustTarget],
        'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
        result.exitCode,
      );
    }

    final builtLib = File.fromUri(cargoTargetDir.uri.resolve('$rustTarget/release/$dylibName'));
    if (!builtLib.existsSync()) {
      throw StateError('Expected built library at ${builtLib.path}');
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/ffi_bridge.dart',
        linkMode: DynamicLoadingBundled(),
        file: builtLib.uri,
      ),
    );
  });
}

void _emitPrebuiltAsset(
  BuildInput input,
  BuildOutputBuilder output,
  String prebuiltDir,
  String rustTarget,
  String dylibName,
) {
  final prebuiltFile = File.fromUri(Directory(prebuiltDir).uri.resolve('$rustTarget/$dylibName'));
  if (!prebuiltFile.existsSync()) {
    throw StateError('CIRCADIAN_ENGINE_PREBUILT_DIR is set but missing: ${prebuiltFile.path}');
  }
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/ffi_bridge.dart',
      linkMode: DynamicLoadingBundled(),
      file: prebuiltFile.uri,
    ),
  );
}

Map<String, String> _buildEnv(CodeConfig codeConfig, String rustTarget, Directory cargoTargetDir) {
  final env = <String, String>{'CARGO_TARGET_DIR': cargoTargetDir.path};
  final cCompiler = codeConfig.cCompiler;
  if (codeConfig.targetOS == OS.android && cCompiler != null) {
    final ccFile = File.fromUri(cCompiler.compiler);
    final api = codeConfig.android.targetNdkApi;
    final ndkTriple = _androidNdkTriples[codeConfig.targetArchitecture] ?? rustTarget;
    final ndkClang = File.fromUri(ccFile.parent.uri.resolve('$ndkTriple$api-clang'));
    final linkerPath = ndkClang.existsSync() ? ndkClang.path : ccFile.path;
    final arPath = cCompiler.archiver.toFilePath();
    final upperTarget = rustTarget.toUpperCase().replaceAll('-', '_');
    final lowerTarget = rustTarget.replaceAll('-', '_');
    env['CARGO_TARGET_${upperTarget}_LINKER'] = linkerPath;
    env['CC_$lowerTarget'] = linkerPath;
    env['AR_$lowerTarget'] = arPath;
  }
  return env;
}

String _resolveRustTarget(OS os, Architecture arch, IOSSdk? iosSdk) {
  if (os == OS.android) {
    return _androidRustTarget(arch, iosSdk);
  }
  if (os == OS.iOS) {
    if (arch == Architecture.arm64) {
      return iosSdk == IOSSdk.iPhoneSimulator ? 'aarch64-apple-ios-sim' : 'aarch64-apple-ios';
    }
    if (arch == Architecture.x64 && iosSdk == IOSSdk.iPhoneSimulator) {
      return 'x86_64-apple-ios';
    }
  }
  final target = _desktopTargets[(os, arch)];
  if (target != null) {
    return target;
  }
  throw UnsupportedError('Unsupported target: os=${os.name}, arch=${arch.name}, iosSdk=$iosSdk');
}

const _desktopTargets = <(OS, Architecture), String>{
  (OS.linux, Architecture.x64): 'x86_64-unknown-linux-gnu',
  (OS.macOS, Architecture.arm64): 'aarch64-apple-darwin',
};

String _androidRustTarget(Architecture arch, IOSSdk? iosSdk) {
  final target = _androidTargets[arch];
  if (target != null) {
    return target;
  }
  throw UnsupportedError('Unsupported target: os=android, arch=${arch.name}, iosSdk=$iosSdk');
}

const _androidTargets = <Architecture, String>{
  Architecture.arm64: 'aarch64-linux-android',
  Architecture.arm: 'armv7-linux-androideabi',
  Architecture.x64: 'x86_64-linux-android',
};

const _androidNdkTriples = <Architecture, String>{
  Architecture.arm64: 'aarch64-linux-android',
  Architecture.arm: 'armv7a-linux-androideabi',
  Architecture.x64: 'x86_64-linux-android',
};

String _dylibFileName(OS os) {
  if (os == OS.macOS || os == OS.iOS) return 'libcircadian_engine.dylib';
  if (os == OS.windows) return 'circadian_engine.dll';
  return 'libcircadian_engine.so';
}

void _registerRustDependencies(Directory rustRoot, BuildOutputBuilder output) {
  final deps = <Uri>[];
  for (final fileName in ['Cargo.toml', 'Cargo.lock']) {
    final file = File.fromUri(rustRoot.uri.resolve(fileName));
    if (file.existsSync()) {
      deps.add(file.uri);
    }
  }
  final cratesDir = Directory.fromUri(rustRoot.uri.resolve('crates/'));
  if (cratesDir.existsSync()) {
    for (final entity in cratesDir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.rs')) {
        deps.add(entity.uri);
      }
    }
  }
  output.dependencies.addAll(deps);
}
