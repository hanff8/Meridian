package bridge

import (
	"fmt"
	"net"
	"strings"

	"github.com/sagernet/sing-box/option"
	E "github.com/sagernet/sing/common/exceptions"
)

// validateClashAPI 在内核真正 start 之前拦住两类危险配置。
//
// sing-box 的 `check config` 完全不校验控制面暴露面：external_controller
// 可以是 0.0.0.0:9090、secret 可以为空（见 sing-box
// experimental/clashapi/server.go 的 authentication：serverSecret == "" 时
// 直接放行所有请求）。这两种情况叠加起来意味着「局域网/公网上任何人都能
// 切换节点、读连接、关连接」，而 check 仍然返回成功。
//
// 这里做兜底校验而不是信任上层合成器：TUN 助手、模板导入、用户手写 raw
// JSON 都能绕过 Dart 侧的策略，所以最后一道闸必须在内核入口。
//
// 规则：
//   - 完全没有 clash_api 块 → 放行（核心可以不带控制面运行）。
//   - 没有 external_controller → 放行（sing-box 不监听 HTTP 控制面，
//     此时 secret 是否为空都不产生暴露面）。
//   - 配了 external_controller 但 secret 为空 → 拒绝。
//   - external_controller 的 host 不是回环地址 → 拒绝。
//
// 返回 nil 表示通过。
func validateClashAPI(opts *option.Options) error {
	if opts == nil || opts.Experimental == nil || opts.Experimental.ClashAPI == nil {
		return nil
	}
	clashAPI := opts.Experimental.ClashAPI

	controller := strings.TrimSpace(clashAPI.ExternalController)
	if controller == "" {
		return nil
	}

	if strings.TrimSpace(clashAPI.Secret) == "" {
		return E.New("clash_api.secret must not be empty: an unauthenticated control plane lets anyone on the network switch outbounds and read connections")
	}

	host := controller
	if h, _, err := net.SplitHostPort(controller); err == nil {
		host = h
	}
	host = strings.Trim(host, "[]")

	if !isLoopbackHost(host) {
		return E.New("clash_api.external_controller must listen on a loopback address, got \"", controller, "\"")
	}
	return nil
}

// isLoopbackHost 判断 host 是否只能被本机访问。
//
// 空串、0.0.0.0、:: 属于通配监听，一律视为非回环：它们会接受来自网络的
// 连接，即使配上 secret 也把控制面暴露给了整个网段。
func isLoopbackHost(host string) bool {
	trimmed := strings.TrimSpace(host)
	if trimmed == "" {
		return false
	}
	if strings.EqualFold(trimmed, "localhost") {
		return true
	}
	if ip := net.ParseIP(trimmed); ip != nil {
		return ip.IsLoopback()
	}
	// 主机名不是 localhost 也不是 IP：无法静态证明它只解析到回环地址。
	return false
}

// allowedClashOrigins 是控制面允许的跨域来源。
//
// sing-box 在 access_control_allow_origin 为空时默认放开为 "*"（见
// experimental/clashapi/server.go），配合浏览器里任意页面就能对
// 127.0.0.1:<clashPort> 发跨域请求。虽然 secret 能挡住无凭据请求，但
// CORS 预检与响应头本身就会泄漏控制面存在与端口，且允许 Authorization
// 头后一旦凭据外泄（历史页面、日志、扩展）即可直接被跨域利用。
//
// 这里固定收敛成「无任何跨域来源」，等价于只允许同源/非浏览器客户端访问：
// 浏览器 origin 必然带端口（http://127.0.0.1:3001），而下面两个无端口条目
// 匹配不到任何真实 origin。实测（真实内核 1.14.6）确认：
//   - Dart 的 http.Client 与 WebSocket 都不发 Origin 头、不走预检，
//     响应里没有 Access-Control-Allow-Origin 也照常 200，所以 App 自身
//     控制面完全不受 CORS 影响；
//   - 任何带端口或外部 origin（含 null）都拿不到
//     Access-Control-Allow-Origin，浏览器据此拒绝跨域读取。
//
// 保留这两个条目只是为了让 allow-list 非空——sing-box 把空列表当作 "*"，
// 反而会放开全部来源。App 内唯一的 WebView（Sub-Store 前端）并不访问
// Clash API，所以没有任何功能依赖这里的跨域放行。
func allowedClashOrigins() []string {
	return []string{
		"http://127.0.0.1",
		"http://localhost",
	}
}

// applyClashAPIHardening 在校验通过后收紧 CORS。
//
// 只在原配置没有显式声明 access_control_allow_origin 时覆盖：用户或模板
// 明确写了来源列表说明是有意为之，不去改它。
func applyClashAPIHardening(opts *option.Options) {
	if opts == nil || opts.Experimental == nil || opts.Experimental.ClashAPI == nil {
		return
	}
	clashAPI := opts.Experimental.ClashAPI
	if len(clashAPI.AccessControlAllowOrigin) > 0 {
		return
	}
	clashAPI.AccessControlAllowOrigin = allowedClashOrigins()
}

// describeClashAPI 用于日志与测试断言，返回脱敏后的控制面描述。
func describeClashAPI(opts *option.Options) string {
	if opts == nil || opts.Experimental == nil || opts.Experimental.ClashAPI == nil {
		return "clash_api: 未启用"
	}
	clashAPI := opts.Experimental.ClashAPI
	secretState := "已设置"
	if strings.TrimSpace(clashAPI.Secret) == "" {
		secretState = "空"
	}
	return fmt.Sprintf(
		"clash_api: %s (secret %s, cors %d 项)",
		clashAPI.ExternalController,
		secretState,
		len(clashAPI.AccessControlAllowOrigin),
	)
}
