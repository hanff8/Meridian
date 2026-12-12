package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"dev.meridian.singbox/core/bridge"
)

func TestReloadResult(t *testing.T) {
	if got := reloadResult(nil); got != "ok" {
		t.Fatalf("reloadResult(nil) = %q, want ok", got)
	}
	if got := reloadResult(errors.New("bad config")); got != "err:bad config" {
		t.Fatalf("reloadResult(err) = %q, want err:bad config", got)
	}
}

func TestWriteFileAtomicReplacesExisting(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "value.txt")
	if err := writeFileAtomic(path, "first"); err != nil {
		t.Fatalf("write first: %v", err)
	}
	if err := writeFileAtomic(path, "second"); err != nil {
		t.Fatalf("write second: %v", err)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	if string(data) != "second" {
		t.Fatalf("content = %q, want second", data)
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatalf("read dir: %v", err)
	}
	if len(entries) != 1 {
		t.Fatalf("temporary files were not cleaned up: %v", entries)
	}
}

func TestValidatePathsAcceptsRegularFileAndDir(t *testing.T) {
	dir := t.TempDir()
	config := filepath.Join(dir, "tun-config.json")
	if err := os.WriteFile(config, []byte("{}"), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	if err := validatePaths(config, dir); err != nil {
		t.Fatalf("validatePaths() = %v, want nil", err)
	}
}

func TestValidatePathsRejectsRelativePaths(t *testing.T) {
	dir := t.TempDir()
	if err := validatePaths("tun-config.json", dir); err == nil ||
		!strings.Contains(err.Error(), "absolute") {
		t.Fatalf("relative config: got %v, want absolute-path error", err)
	}
	config := filepath.Join(dir, "tun-config.json")
	if err := os.WriteFile(config, []byte("{}"), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	if err := validatePaths(config, "relative-workdir"); err == nil ||
		!strings.Contains(err.Error(), "absolute") {
		t.Fatalf("relative workdir: got %v, want absolute-path error", err)
	}
}

func TestValidatePathsRejectsMissingConfig(t *testing.T) {
	dir := t.TempDir()
	err := validatePaths(filepath.Join(dir, "missing.json"), dir)
	if err == nil || !strings.Contains(err.Error(), "stat config") {
		t.Fatalf("got %v, want stat config error", err)
	}
}

func TestValidatePathsRejectsFileAsWorkdir(t *testing.T) {
	dir := t.TempDir()
	config := filepath.Join(dir, "tun-config.json")
	if err := os.WriteFile(config, []byte("{}"), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	err := validatePaths(config, config)
	if err == nil || !strings.Contains(err.Error(), "not a directory") {
		t.Fatalf("got %v, want not-a-directory error", err)
	}
}

func TestValidatePathsRejectsSymlink(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, "real.json")
	if err := os.WriteFile(target, []byte("{}"), 0o600); err != nil {
		t.Fatalf("write target: %v", err)
	}
	link := filepath.Join(dir, "link.json")
	if err := os.Symlink(target, link); err != nil {
		// Windows 上创建符号链接需要开发者模式或管理员权限。
		t.Skipf("symlink unsupported on this host: %v", err)
	}
	err := validatePaths(link, dir)
	if err == nil || !strings.Contains(err.Error(), "symlink") {
		t.Fatalf("got %v, want symlink rejection", err)
	}
}

func TestHandleReloadWritesErrorResultWhenConfigMissing(t *testing.T) {
	dir := t.TempDir()
	reloadFile := filepath.Join(dir, "tun-helper.reload")
	if err := os.WriteFile(reloadFile, []byte("reload"), 0o600); err != nil {
		t.Fatalf("write sentinel: %v", err)
	}
	opts := options{
		configPath: filepath.Join(dir, "missing.json"),
		workDir:    dir,
		reloadFile: reloadFile,
	}

	handleReload(opts, bridge.Default())

	result, err := os.ReadFile(reloadFile + ".result")
	if err != nil {
		t.Fatalf("read reload result: %v", err)
	}
	if !strings.HasPrefix(string(result), "err:") {
		t.Fatalf("result = %q, want err: prefix", result)
	}
	if fileExists(reloadFile) {
		t.Fatal("reload sentinel should be removed after handling")
	}
}

func TestHandleReloadRejectsInvalidJSON(t *testing.T) {
	dir := t.TempDir()
	config := filepath.Join(dir, "tun-config.json")
	if err := os.WriteFile(config, []byte(`{"outbounds": [`), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	reloadFile := filepath.Join(dir, "tun-helper.reload")
	if err := os.WriteFile(reloadFile, []byte("reload"), 0o600); err != nil {
		t.Fatalf("write sentinel: %v", err)
	}
	handleReload(options{
		configPath: config,
		workDir:    dir,
		reloadFile: reloadFile,
	}, bridge.Default())

	result, err := os.ReadFile(reloadFile + ".result")
	if err != nil {
		t.Fatalf("read reload result: %v", err)
	}
	if !strings.HasPrefix(string(result), "err:") {
		t.Fatalf("result = %q, want err: prefix", result)
	}
	if fileExists(reloadFile) {
		t.Fatal("reload sentinel should be removed after handling")
	}
}

func TestHandleReloadRejectsSymlinkConfig(t *testing.T) {
	dir := t.TempDir()
	realConfig := filepath.Join(dir, "real.json")
	if err := os.WriteFile(realConfig, []byte(`{}`), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	link := filepath.Join(dir, "link.json")
	if err := os.Symlink(realConfig, link); err != nil {
		t.Skipf("symlink unsupported on this host: %v", err)
	}
	reloadFile := filepath.Join(dir, "tun-helper.reload")
	if err := os.WriteFile(reloadFile, []byte("reload"), 0o600); err != nil {
		t.Fatalf("write sentinel: %v", err)
	}
	handleReload(options{
		configPath: link,
		workDir:    dir,
		reloadFile: reloadFile,
	}, bridge.Default())

	result, err := os.ReadFile(reloadFile + ".result")
	if err != nil {
		t.Fatalf("read reload result: %v", err)
	}
	if !strings.Contains(string(result), "symlink") {
		t.Fatalf("result = %q, want symlink rejection", result)
	}
}
