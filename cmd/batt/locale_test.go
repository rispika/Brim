package main

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/schedule"
)

func TestCLILanguageSelection(t *testing.T) {
	for _, tt := range []struct {
		name   string
		env    map[string]string
		system []string
		want   bool
	}{
		{"system preference order", nil, []string{"ja-JP", "zh-Hans-CN", "en"}, true},
		{"English before Chinese", nil, []string{"en", "zh-CN"}, false},
		{"unsupported system languages", nil, []string{"ja-JP"}, false},
		{"terminal language", map[string]string{"LANG": "zh_CN.UTF-8"}, []string{"en"}, true},
		{"explicit override", map[string]string{"BRIM_LANGUAGE": "en", "LC_ALL": "zh_CN.UTF-8"}, []string{"zh"}, false},
		{"explicit system", map[string]string{"BRIM_LANGUAGE": "system", "LC_ALL": "C"}, []string{"zh"}, true},
	} {
		t.Run(tt.name, func(t *testing.T) {
			got := selectChineseCLI(func(key string) string { return tt.env[key] }, func() []string { return tt.system })
			if got != tt.want {
				t.Errorf("Chinese selected = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestLocalizedCLIHelp(t *testing.T) {
	previous := chineseCLI
	chineseCLI = true
	t.Cleanup(func() { chineseCLI = previous })

	for _, tt := range []struct {
		args []string
		want []string
	}{
		{[]string{"--help"}, []string{"用法：", "基本命令：", "选项："}},
		{[]string{"automation", "add", "--help"}, []string{"创建自动化规则", "--action", "执行操作：", "全局选项："}},
		{[]string{"completion", "zsh", "--help"}, []string{"生成 Zsh 的自动补全脚本", "brim completion zsh"}},
	} {
		cmd := NewCommand()
		var output strings.Builder
		cmd.SetOut(&output)
		cmd.SetArgs(tt.args)
		if err := cmd.Execute(); err != nil {
			t.Fatalf("%v: %v", tt.args, err)
		}
		for _, want := range tt.want {
			if !strings.Contains(output.String(), want) {
				t.Errorf("%v: output is missing %q", tt.args, want)
			}
		}
	}

	// JSON is a public script interface, even when human-readable copy is Chinese.
	cmd := NewCommand()
	var output strings.Builder
	cmd.SetOut(&output)
	if err := printAutomationJSON(cmd, []schedule.Rule{{Name: "My rule", Action: schedule.ActionSetLimit}}); err != nil {
		t.Fatal(err)
	}
	var rules []schedule.Rule
	if err := json.Unmarshal([]byte(output.String()), &rules); err != nil {
		t.Fatal(err)
	}
	if len(rules) != 1 || rules[0].Action != schedule.ActionSetLimit || rules[0].Name != "My rule" {
		t.Errorf("unexpected rule JSON: %s", &output)
	}
}
