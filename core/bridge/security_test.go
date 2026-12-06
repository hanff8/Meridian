package bridge

import (
	"strings"
	"testing"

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
