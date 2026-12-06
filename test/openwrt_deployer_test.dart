import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/deploy/openwrt_deployer.dart';
import 'package:meridian/core/models/deploy_settings.dart';

class _FakeCall {
  const _FakeCall(
    this.executable,
    this.args,
    this.stdin,
    this.environment,
  );

  final String executable;
  final List<String> args;
  final String? stdin;
  final Map<String, String>? environment;

  String get remoteCommand => args.isEmpty ? '' : args.last;
}

class _FakeResponse {
  const _FakeResponse({
    this.exitCode = 0,
    this.stdout = '',
    this.stderr = '',
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

class FakeProcessRunner implements ProcessRunner {
  FakeProcessRunner();

  // ignore: library_private_types_in_public_api
  final List<_FakeCall> calls = [];
  final Map<int, _FakeResponse> _responses = <int, _FakeResponse>{};

  /// 记录调用瞬间 askpass 脚本的实际内容，用于验证密码未落盘。
  String? askpassScriptSnapshot;

  void respondAt(
    int index, {
    int exitCode = 0,
    String stdout = '',
    String stderr = '',
  }) {
    _responses[index] = _FakeResponse(
      exitCode: exitCode,
      stdout: stdout,
      stderr: stderr,
    );
  }

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> args, {
    String? stdin,
    Map<String, String>? environment,
  }) async {
    final scriptPath = environment?['SSH_ASKPASS'];
    if (scriptPath != null) {
      askpassScriptSnapshot = File(scriptPath).readAsStringSync();
    }
    final index = calls.length;
    calls.add(
      _FakeCall(
        executable,
        List<String>.unmodifiable(args),
        stdin,
        environment == null
            ? null
            : Map<String, String>.unmodifiable(environment),
      ),
    );
    final response = _responses[index] ?? const _FakeResponse();
    return ProcessResult(
      index + 1,
      response.exitCode,
      response.stdout,
      response.stderr,
    );
  }
}

void main() {
  group('OpenWrtDeploySettings', () {
    test('JSON 往返保持字段一致', () {
      const settings = OpenWrtDeploySettings(
        host: '192.168.1.9',
        user: 'admin',
        port: 2222,
        remoteConfigPath: '/opt/sing-box/config.json',
        serviceName: 'sb',
        timeoutSeconds: 30,
      );
      final restored = OpenWrtDeploySettings.fromJson(settings.toJson());
      expect(restored.host, '192.168.1.9');
      expect(restored.user, 'admin');
      expect(restored.port, 2222);
      expect(restored.remoteConfigPath, '/opt/sing-box/config.json');
      expect(restored.serviceName, 'sb');
      expect(restored.timeoutSeconds, 30);
      expect(restored.sshTarget, 'admin@192.168.1.9');
    });

    test('copyWith 只覆盖指定字段', () {
      const settings = OpenWrtDeploySettings();
      final copied = settings.copyWith(port: 2222);
      expect(copied.port, 2222);
      expect(copied.host, settings.host);
      expect(copied.sshTarget, settings.sshTarget);
    });
  });

  group('OpenWrtDeployer', () {
    test('controlService 拒绝非白名单动作', () async {
      final runner = FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      final result = await deployer.controlService('restart; rm -rf /');
      expect(result.success, isFalse);
      expect(runner.calls, isEmpty);
      expect(result.stderr, contains('不支持'));
    });

    test('controlService 白名单动作生成正确命令', () async {
      final runner = FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      final result = await deployer.controlService('RESTART');
      expect(result.success, isTrue);
      expect(runner.calls.length, 1);
      final call = runner.calls.single;
      expect(call.executable, 'ssh');
      expect(call.args, contains('root@192.168.31.1'));
      expect(call.args.last, '/etc/init.d/sing-box restart');
    });

    test('deployAndStart 按备份、推送、校验、重启顺序执行', () async {
      final runner = FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      const config = '{"log":{"level":"info"}}';
      final result = await deployer.deployAndStart(config);
      expect(result.success, isTrue);
      expect(runner.calls.length, 4);
      final commands = runner.calls.map((c) => c.remoteCommand).toList();
      expect(commands[0], contains('if [ -f'));
      expect(commands[0], contains('cp -f'));
      expect(commands[0], matches(RegExp(r'config\.json\.bak-\d{8}-\d{6}')));
      expect(commands[1], contains('mkdir -p'));
      expect(commands[1], contains('cat >'));
      expect(runner.calls[1].stdin, config);
      expect(commands[2], contains('python3 -m json.tool'));
      expect(commands[3], contains('/etc/init.d/sing-box restart'));
    });

    test('deployAndStart 在备份失败时短路', () async {
      final runner = FakeProcessRunner()
        ..respondAt(0, exitCode: 1, stderr: 'permission denied');
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      final result = await deployer.deployAndStart('{}');
      expect(result.success, isFalse);
      expect(runner.calls.length, 1);
      expect(result.stderr, contains('备份旧配置失败'));
      expect(result.stderr, contains('permission denied'));
    });

    test('配置正文通过 stdin 传递而非命令行参数', () async {
      final runner = FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      const config = '{"secret":"unit-test-marker"}';
      await deployer.pushConfig(config);
      final call = runner.calls.single;
      expect(call.stdin, config);
      expect(call.args.join(' '), isNot(contains('unit-test-marker')));
    });

    test('解析服务状态输出', () {
      expect(
        parseOpenWrtServiceState('sing-box is running'),
        OpenWrtServiceState.running,
      );
      expect(
        parseOpenWrtServiceState('not running'),
        OpenWrtServiceState.stopped,
      );
      expect(
        parseOpenWrtServiceState('pid 1234'),
        OpenWrtServiceState.running,
      );
      expect(
        parseOpenWrtServiceState('unknown state'),
        OpenWrtServiceState.unknown,
      );
    });

    test('密码认证按平台注入且不泄露到脚本或输出', () async {
      const fakePassword = 'dummy-test-value';
      final runner = FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(password: fakePassword),
        runner: runner,
      );
      final description = deployer.describeTransport();
      expect(description, isNot(contains(fakePassword)));
      final result = await deployer.checkConnection();
      expect(result.success, isTrue);
      expect(result.stdout, isNot(contains(fakePassword)));
      expect(result.stderr, isNot(contains(fakePassword)));
      final sshCall = runner.calls.last;
      expect(sshCall.remoteCommand, 'echo ok');
      if (Platform.isWindows) {
        expect(runner.calls.length, 1);
        expect(sshCall.executable, 'ssh');
        final env = sshCall.environment;
        expect(env, isNotNull);
        expect(env, containsPair('MERDIAN_SSH_PASSWORD', fakePassword));
        expect(env, containsPair('SSH_ASKPASS_REQUIRE', 'force'));
        expect(env, containsPair('DISPLAY', ':0'));
        expect(env!['SSH_ASKPASS'], endsWith('askpass.cmd'));
        expect(runner.askpassScriptSnapshot, contains('@echo off'));
        expect(
          runner.askpassScriptSnapshot,
          contains('echo %MERDIAN_SSH_PASSWORD%'),
        );
        expect(runner.askpassScriptSnapshot, isNot(contains(fakePassword)));
      } else {
        expect(sshCall.executable, anyOf('ssh', 'sshpass'));
      }
    });
  });
}
