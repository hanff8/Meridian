// Command tunhelper runs sing-box in a separate, privileged process so that
// macOS can create a utun interface. The GUI stays unprivileged and keeps
// controlling the core through the Clash API exposed by this process.
package main

import (
	"flag"
	"fmt"
	"os"
	"os/signal"
	"syscall"

	"dev.meridian.singbox/core/bridge"
)

func main() {
	configPath := flag.String("config", "", "absolute path to the sing-box JSON config")
	workDir := flag.String("workdir", "", "runtime working directory")
	flag.Parse()

	if *configPath == "" {
		fmt.Fprintln(os.Stderr, "tunhelper: -config is required")
		os.Exit(2)
	}

	data, err := os.ReadFile(*configPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: read config: %v\n", err)
		os.Exit(1)
	}

	manager := bridge.Default()
	if err := manager.Start(string(data), *workDir); err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: start sing-box: %v\n", err)
		os.Exit(1)
	}
	fmt.Printf("tunhelper: sing-box %s started in privileged mode (pid=%d)\n", bridge.VersionString(), os.Getpid())

	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGTERM, syscall.SIGINT)
	<-signals

	if err := manager.Stop(); err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: stop sing-box: %v\n", err)
	}
	fmt.Println("tunhelper: stopped")
}
