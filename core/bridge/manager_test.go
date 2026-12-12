package bridge

import (
	stdjson "encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/sing-box/log"
)

// tempWorkDir 为启动真实内核的用例创建独立临时目录，并在清理阶段先切回
// 原工作目录再删除临时目录：Manager.Start 会调用 os.Chdir(workDir)，
// 若不还原 cwd，Linux 下后续传入 "" 的用例会在已删除目录里因 open cache.db
// 失败，Windows 下 t.TempDir() 清理则会因目录被当前进程占用而报错。
func tempWorkDir(t *testing.T) string {
	t.Helper()
	origDir, err := os.Getwd()
	if err != nil {
		t.Fatalf("Getwd failed: %v", err)
	}
	dir := t.TempDir()
	// t.Cleanup 按 LIFO 执行：后注册的 Chdir 先执行，保证 t.TempDir 删除时不占用目录。
	t.Cleanup(func() {
		_ = os.Chdir(origDir)
	})
	return dir
}

func freePort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("failed to allocate free port: %v", err)
	}
	defer ln.Close()
	return ln.Addr().(*net.TCPAddr).Port
}

func TestCheckStartClashAPIAndStop(t *testing.T) {
	mixedPort := freePort(t)
	clashPort := freePort(t)

	cfg := fmt.Sprintf(`{
  "log": {
    "level": "info"
  },
  "dns": {
    "servers": [
      {
        "type": "local",
        "tag": "dns-local"
      }
    ],
    "final": "dns-local"
  },
  "inbounds": [
    {
      "type": "mixed",
      "tag": "mixed-in",
      "listen": "127.0.0.1",
      "listen_port": %d
    }
  ],
  "outbounds": [
    {
      "type": "selector",
      "tag": "proxy",
      "outbounds": ["direct"],
      "default": "direct"
    },
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "default_domain_resolver": "dns-local",
    "rules": [
      {
        "action": "sniff"
      },
      {
        "protocol": "dns",
        "action": "hijack-dns"
      }
    ],
    "final": "proxy"
  },
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:%d",
      "secret": "test-secret",
      "default_mode": "rule"
    }
  }
}`, mixedPort, clashPort)

	mgr := Default()
	if err := mgr.CheckConfig(cfg); err != nil {
		t.Fatalf("CheckConfig failed: %v", err)
	}

	if err := mgr.CheckConfig(`{"inbounds":[{"type":"nonexistent"}]}`); err == nil {
		t.Fatalf("expected invalid config to fail CheckConfig")
	}

	workDir := tempWorkDir(t)
	if err := mgr.Start(cfg, workDir); err != nil {
		t.Fatalf("Start failed: %v", err)
	}
	defer mgr.Stop()

	status := mgr.Status()
	if !status.Running {
		t.Fatalf("expected manager to report running=true")
	}

	req, err := http.NewRequest("GET", fmt.Sprintf("http://127.0.0.1:%d/proxies", clashPort), nil)
	if err != nil {
		t.Fatalf("NewRequest failed: %v", err)
	}
	req.Header.Set("Authorization", "Bearer test-secret")

	var resp *http.Response
	for i := 0; i < 15; i++ {
		resp, err = http.DefaultClient.Do(req)
		if err == nil {
			break
		}
		time.Sleep(80 * time.Millisecond)
	}
	if err != nil {
		t.Fatalf("Clash API unreachable: %v", err)
	}
	defer resp.Body.Close()

	bodyBytes, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 || !strings.Contains(string(bodyBytes), `"proxy"`) {
		t.Fatalf("unexpected Clash API /proxies response (%d): %s", resp.StatusCode, string(bodyBytes))
	}

	if err := mgr.Stop(); err != nil {
		t.Fatalf("Stop failed: %v", err)
	}
	if mgr.Status().Running {
		t.Fatalf("expected running=false after Stop")
	}
}

func TestInvalidReloadKeepsRunningInstance(t *testing.T) {
	mixedPort := freePort(t)
	clashPort := freePort(t)
	cfg := fmt.Sprintf(`{
  "log": {"level": "info"},
  "inbounds": [
    {"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": %d}
  ],
  "outbounds": [
    {"type": "direct", "tag": "direct"}
  ],
  "route": {"final": "direct"},
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:%d",
      "secret": "invalid-reload-secret",
      "default_mode": "rule"
    }
  }
}`, mixedPort, clashPort)

	mgr := Default()
	defer mgr.Stop()
	workDir := tempWorkDir(t)
	if err := mgr.Start(cfg, workDir); err != nil {
		t.Fatalf("Start failed: %v", err)
	}

	// 新配置语法错误时不能先停旧实例；否则一次手滑就会把正在用的隧道打掉。
	if err := mgr.Reload(`{"outbounds": [`, workDir); err == nil {
		t.Fatal("expected invalid reload to fail")
	}
	if !mgr.Status().Running {
		t.Fatal("invalid reload should keep the previous instance running")
	}

	req, err := http.NewRequest("GET", fmt.Sprintf("http://127.0.0.1:%d/version", clashPort), nil)
	if err != nil {
		t.Fatalf("NewRequest failed: %v", err)
	}
	req.Header.Set("Authorization", "Bearer invalid-reload-secret")
	resp, err := (&http.Client{Timeout: 2 * time.Second}).Do(req)
	if err != nil {
		t.Fatalf("Clash API unreachable after invalid reload: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("Clash API status = %d, want 200", resp.StatusCode)
	}
}

func TestRingLoggerRespectsConfiguredLevel(t *testing.T) {
	r := newRingLogger()

	// 默认阈值为 info：允许 info/warn/error/fatal/panic，丢弃 debug/trace。
	r.WriteMessage(log.LevelTrace, "trace msg")
	r.WriteMessage(log.LevelDebug, "debug msg")
	r.WriteMessage(log.LevelInfo, "info msg")
	r.WriteMessage(log.LevelWarn, "warn msg")
	r.WriteMessage(log.LevelError, "error msg")
	r.WriteMessage(log.LevelFatal, "fatal msg")
	r.WriteMessage(log.LevelPanic, "panic msg")

	records, seq := r.ReadSince(0)
	if len(records) != 5 {
		t.Fatalf("default info level expected 5 records, got %d: %+v", len(records), records)
	}
	for _, rec := range records {
		if rec.Level == "debug" || rec.Level == "trace" {
			t.Fatalf("unexpected lower-level record %+v under info threshold", rec)
		}
	}

	// 提高阈值到 warn：后续 info/debug/trace 与内部 info 日志均被丢弃；
	// 且从 seq=0 重读时旧的 info 也会被过滤。
	r.SetLevel(parseConfiguredLevel("warning"))
	r.WriteMessage(log.LevelInfo, "info after warn")
	r.AppendInternal("info", "internal info after warn")
	r.AppendInternal("warn", "internal warn after warn")
	r.AppendInternal("error", "internal error after warn")

	delta, _ := r.ReadSince(seq)
	if len(delta) != 2 {
		t.Fatalf("warn threshold expected 2 new records, got %d: %+v", len(delta), delta)
	}
	if delta[0].Level != "warn" || delta[1].Level != "error" {
		t.Fatalf("unexpected delta levels: %+v", delta)
	}

	allUnderWarn, _ := r.ReadSince(0)
	for _, rec := range allUnderWarn {
		if parseConfiguredLevel(rec.Level) > log.LevelWarn {
			t.Fatalf("ReadSince(0) leaked record above warn threshold: %+v", rec)
		}
	}

	// 提高阈值到 error：只允许 error/fatal/panic。
	r.SetLevel(parseConfiguredLevel("ERROR"))
	_, seqBeforeError := r.ReadSince(0)
	r.WriteMessage(log.LevelWarn, "warn dropped")
	r.WriteMessage(log.LevelInfo, "info dropped")
	r.WriteMessage(log.LevelError, "error kept")
	r.WriteMessage(log.LevelFatal, "fatal kept")

	errOnly, _ := r.ReadSince(seqBeforeError)
	if len(errOnly) != 2 || errOnly[0].Level != "error" || errOnly[1].Level != "fatal" {
		t.Fatalf("error threshold expected [error, fatal], got %+v", errOnly)
	}
}

func TestStartRespectsLogLevelOnRealCore(t *testing.T) {
	mixedPort := freePort(t)
	clashPort := freePort(t)

	buildCfg := func(level string) string {
		return fmt.Sprintf(`{
  "log": {
    "level": "%s"
  },
  "dns": {
    "servers": [
      {
        "type": "local",
        "tag": "dns-local"
      }
    ],
    "final": "dns-local"
  },
  "inbounds": [
    {
      "type": "mixed",
      "tag": "mixed-in",
      "listen": "127.0.0.1",
      "listen_port": %d
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "default_domain_resolver": "dns-local",
    "final": "direct"
  },
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:%d",
      "secret": "log-level-secret",
      "default_mode": "rule"
    }
  }
}`, level, mixedPort, clashPort)
	}

	workDir := tempWorkDir(t)
	mgr := &Manager{logger: newRingLogger()}
	if err := mgr.Start(buildCfg("error"), workDir); err != nil {
		t.Fatalf("Start(error) failed: %v", err)
	}
	defer mgr.Stop()

	// 等待内核启动日志全部落盘后再读。
	time.Sleep(150 * time.Millisecond)

	var res LogsResult
	if err := stdjson.Unmarshal([]byte(mgr.ReadLogsJSON(0)), &res); err != nil {
		t.Fatalf("Unmarshal ReadLogsJSON failed: %v", err)
	}
	for _, rec := range res.Logs {
		if parseConfiguredLevel(rec.Level) > log.LevelError {
			t.Fatalf("log.level=error leaked non-error record: %+v", rec)
		}
	}

	// 验证 Clash API /logs?level=warn 与 /logs?level=error 均可被 sing-box 接受。
	client := &http.Client{Timeout: 300 * time.Millisecond}
	for _, level := range []string{"debug", "info", "warn", "error"} {
		req, err := http.NewRequest("GET", fmt.Sprintf("http://127.0.0.1:%d/logs?level=%s", clashPort, level), nil)
		if err != nil {
			t.Fatalf("NewRequest failed: %v", err)
		}
		req.Header.Set("Authorization", "Bearer log-level-secret")
		resp, err := client.Do(req)
		if err != nil {
			// 长连接流在无新日志时客户端超时属于预期行为；非 200 会立刻返回。
			continue
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("Clash API /logs?level=%s returned unexpected status %d", level, resp.StatusCode)
		}
	}

	// 热重载切换为 info 后，启动信息应当能够正常写入环形日志。
	if err := mgr.Reload(buildCfg("info"), workDir); err != nil {
		t.Fatalf("Reload(info) failed: %v", err)
	}
	time.Sleep(150 * time.Millisecond)

	var infoRes LogsResult
	if err := stdjson.Unmarshal([]byte(mgr.ReadLogsJSON(res.NextSeq)), &infoRes); err != nil {
		t.Fatalf("Unmarshal ReadLogsJSON after reload failed: %v", err)
	}
	hasInfo := false
	for _, rec := range infoRes.Logs {
		if rec.Level == "info" {
			hasInfo = true
		}
		if rec.Level == "debug" || rec.Level == "trace" {
			t.Fatalf("log.level=info leaked lower-level record: %+v", rec)
		}
	}
	if !hasInfo {
		t.Fatalf("expected info records after Reload(info), got %+v", infoRes.Logs)
	}
}
