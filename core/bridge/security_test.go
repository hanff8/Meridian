package bridge

import (
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/sing-box/option"
)

func clashOpts(controller string, secret string) *option.Options {
	opts := &option.Options{}
	opts.Experimental = &option.ExperimentalOptions{
		ClashAPI: &option.ClashAPIOptions{
			ExternalController: controller,
			Secret:             secret,
		},
	}
	return opts
}

func TestValidateClashAPIRejectsEmptySecret(t *testing.T) {
	for _, secret := range []string{"", "   ", "\t"} {
		opts := clashOpts("127.0.0.1:19090", secret)
		err := validateClashAPI(opts)
		if err == nil {
			t.Fatalf("expected empty secret %q to be rejected", secret)
		}
		if !strings.Contains(err.Error(), "secret must not be empty") {
			t.Fatalf("unexpected error for secret %q: %v", secret, err)
		}
	}
}

func TestValidateClashAPIRejectsNonLoopbackController(t *testing.T) {
	cases := []string{
		"0.0.0.0:9090",
		"192.168.1.10:9090",
		"[::]:9090",
		"example.com:9090",
		":9090",
	}
	for _, controller := range cases {
		opts := clashOpts(controller, "s3cret")
		err := validateClashAPI(opts)
		if err == nil {
			t.Fatalf("expected non-loopback controller %q to be rejected", controller)
		}
		if !strings.Contains(err.Error(), "loopback") {
			t.Fatalf("unexpected error for controller %q: %v", controller, err)
		}
	}
}

func TestValidateClashAPIAcceptsLoopbackControllers(t *testing.T) {
	cases := []string{
		"127.0.0.1:19090",
		"127.0.0.2:9090",
		"localhost:9090",
		"[::1]:9090",
	}
	for _, controller := range cases {
		opts := clashOpts(controller, "s3cret")
		if err := validateClashAPI(opts); err != nil {
			t.Fatalf("expected loopback controller %q to pass, got %v", controller, err)
		}
	}
}

func TestValidateClashAPIAllowsMissingBlock(t *testing.T) {
	if err := validateClashAPI(nil); err != nil {
		t.Fatalf("nil options should pass: %v", err)
	}
	if err := validateClashAPI(&option.Options{}); err != nil {
		t.Fatalf("options without experimental should pass: %v", err)
	}
	opts := &option.Options{}
	opts.Experimental = &option.ExperimentalOptions{}
	if err := validateClashAPI(opts); err != nil {
		t.Fatalf("options without clash_api should pass: %v", err)
	}
}

// 没有 external_controller 时 sing-box 不监听 HTTP 控制面，此时即使
// secret 为空也不产生暴露面，不应被拒绝。
func TestValidateClashAPIAllowsEmptyController(t *testing.T) {
	opts := clashOpts("", "")
	if err := validateClashAPI(opts); err != nil {
		t.Fatalf("clash_api without external_controller should pass: %v", err)
	}
}

func TestApplyClashAPIHardeningTightensDefaultCORS(t *testing.T) {
	opts := clashOpts("127.0.0.1:19090", "s3cret")
	applyClashAPIHardening(opts)

	origins := opts.Experimental.ClashAPI.AccessControlAllowOrigin
	if len(origins) == 0 {
		t.Fatal("expected CORS origins to be populated")
	}
	for _, origin := range origins {
		if origin == "*" {
			t.Fatal("wildcard origin must not survive hardening")
		}
	}
}

func TestApplyClashAPIHardeningKeepsExplicitOrigins(t *testing.T) {
	opts := clashOpts("127.0.0.1:19090", "s3cret")
	opts.Experimental.ClashAPI.AccessControlAllowOrigin = []string{"https://intranet.example"}

	applyClashAPIHardening(opts)

	got := opts.Experimental.ClashAPI.AccessControlAllowOrigin
	if len(got) != 1 || got[0] != "https://intranet.example" {
		t.Fatalf("explicit origins must be preserved, got %v", got)
	}
}

// 校验必须在 CheckConfig 之外单独生效：sing-box 的 check 不看 secret 与
// 监听地址，这正是本兜底存在的原因。
func TestCheckConfigStillPassesUnsafeConfig(t *testing.T) {
	mgr := Default()
	unsafe := `{
  "inbounds": [{"type":"mixed","tag":"mixed-in","listen":"127.0.0.1","listen_port":17890}],
  "outbounds": [{"type":"direct","tag":"direct"}],
  "experimental": {"clash_api": {"external_controller": "0.0.0.0:19090"}}
}`
	if err := mgr.CheckConfig(unsafe); err != nil {
		t.Fatalf("sing-box check is expected to accept an unsafe config: %v", err)
	}

	opts, _, err := ParseAndValidate(unsafe)
	if err != nil {
		t.Fatalf("ParseAndValidate failed: %v", err)
	}
	if err := validateClashAPI(&opts); err == nil {
		t.Fatal("validateClashAPI must reject what CheckConfig accepts")
	}
}

// 真实内核下的 CORS 行为断言。
//
// 纯函数单测只能证明 AccessControlAllowOrigin 被填上了，不能证明内核
// 真的按它应答。这里启动 sing-box 发真实 HTTP 请求，确认两件事：
//  1. App 自身控制面不受影响——Dart 的 http.Client / WebSocket 不发
//     Origin 头，拿不到 Access-Control-Allow-Origin 也必须照常 200；
//  2. 浏览器跨域读取被拒——任何带端口或外部 origin 都拿不到
//     Access-Control-Allow-Origin（浏览器据此拒绝读取响应）。
func TestStartAppliesCORSAllowListOnRealCore(t *testing.T) {
	clashPort := freePort(t)
	mixedPort := freePort(t)
	cfg := fmt.Sprintf(`{
  "log": {"level": "info"},
  "dns": {"servers": [{"type":"local","tag":"dns-local"}], "final": "dns-local"},
  "inbounds": [{"type":"mixed","tag":"mixed-in","listen":"127.0.0.1","listen_port":%d}],
  "outbounds": [
    {"type":"selector","tag":"proxy","outbounds":["direct"],"default":"direct"},
    {"type":"direct","tag":"direct"}
  ],
  "route": {"final": "proxy"},
  "experimental": {"clash_api": {"external_controller":"127.0.0.1:%d","secret":"s3cret"}}
}`, mixedPort, clashPort)

	mgr := Default()
	if err := mgr.Start(cfg, tempWorkDir(t)); err != nil {
		t.Fatalf("Start failed: %v", err)
	}
	defer mgr.Stop()

	base := fmt.Sprintf("http://127.0.0.1:%d", clashPort)
	client := &http.Client{Timeout: 3 * time.Second}

	get := func(origin string) *http.Response {
		t.Helper()
		req, err := http.NewRequest("GET", base+"/version", nil)
		if err != nil {
			t.Fatalf("NewRequest failed: %v", err)
		}
		req.Header.Set("Authorization", "Bearer s3cret")
		if origin != "" {
			req.Header.Set("Origin", origin)
		}
		var resp *http.Response
		for i := 0; i < 30; i++ {
			resp, err = client.Do(req)
			if err == nil {
				break
			}
			time.Sleep(80 * time.Millisecond)
		}
		if err != nil {
			t.Fatalf("Clash API unreachable (origin=%q): %v", origin, err)
		}
		io.Copy(io.Discard, resp.Body)
		resp.Body.Close()
		return resp
	}

	// App 自身：Dart 不发 Origin，必须 200。
	if resp := get(""); resp.StatusCode != 200 {
		t.Fatalf("Dart-style request without Origin must succeed, got %d", resp.StatusCode)
	}

	// 浏览器跨域：带端口与外部来源一律拿不到 Allow-Origin。
	for _, origin := range []string{
		"http://127.0.0.1:3001",
		"http://localhost:3001",
		"https://evil.example",
		"null",
	} {
		if got := get(origin).Header.Get("Access-Control-Allow-Origin"); got != "" {
			t.Errorf("origin %q must not be granted CORS access, got Allow-Origin=%q", origin, got)
		}
	}

	// 白名单条目本身仍生效，证明 allow-list 真的被内核采用。
	if got := get("http://127.0.0.1").Header.Get("Access-Control-Allow-Origin"); got != "http://127.0.0.1" {
		t.Errorf("allow-listed origin must be echoed, got %q", got)
	}

	// 无凭据必须 401：收紧 CORS 不等于可以省掉鉴权。
	req, err := http.NewRequest("GET", base+"/version", nil)
	if err != nil {
		t.Fatalf("NewRequest failed: %v", err)
	}
	resp, err := client.Do(req)
	if err != nil {
		t.Fatalf("unauthenticated request failed: %v", err)
	}
	io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("unauthenticated request must be rejected, got %d", resp.StatusCode)
	}
}
