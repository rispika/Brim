package main

import (
	"fmt"
	"os"
	"strings"

	"github.com/spf13/cobra"
	"github.com/spf13/pflag"
)

// Set once at startup. Daemon protocol values and JSON output are independent of this choice.
var chineseCLI bool

func selectChineseCLI(getenv func(string) string, preferredLanguages func() []string) bool {
	for _, key := range []string{"BRIM_LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"} {
		value := strings.TrimSpace(getenv(key))
		if value == "" {
			continue
		}
		if key == "BRIM_LANGUAGE" && strings.EqualFold(value, "system") {
			break
		}
		return languageCode(value) == "zh"
	}

	for _, language := range preferredLanguages() {
		switch languageCode(language) {
		case "zh":
			return true
		case "en":
			return false
		}
	}
	return false
}

func languageCode(locale string) string {
	if index := strings.IndexAny(locale, "-_.@"); index >= 0 {
		locale = locale[:index]
	}
	return strings.ToLower(locale)
}

func cliText(english string) string {
	if chineseCLI {
		if chinese, ok := cliChinese[english]; ok {
			return chinese
		}
	}
	return english
}

// Cobra and pflag provide their own validation errors before Brim handlers run.
func localizedCLIError(err error) string {
	switch flagError := err.(type) {
	case *pflag.NotExistError:
		if flagError.GetSpecifiedShortnames() != "" {
			return fmt.Sprintf("未知选项 -%s", flagError.GetSpecifiedName())
		}
		return fmt.Sprintf("未知选项 --%s", flagError.GetSpecifiedName())
	case *pflag.ValueRequiredError:
		return fmt.Sprintf("选项 --%s 需要参数", flagError.GetFlag().Name)
	case *pflag.InvalidValueError:
		return fmt.Sprintf("选项 --%s 的值 %q 无效", flagError.GetFlag().Name, flagError.GetValue())
	case *pflag.InvalidSyntaxError:
		return fmt.Sprintf("无效的选项语法：%s", flagError.GetSpecifiedFlag())
	}
	message := err.Error()
	if strings.HasPrefix(message, "unknown command ") {
		var command, parent string
		if n, _ := fmt.Sscanf(message, "unknown command %q for %q", &command, &parent); n == 2 {
			result := fmt.Sprintf("%s 的未知子命令：%s", parent, command)
			if _, suggestions, ok := strings.Cut(message, "\n\nDid you mean this?\n"); ok {
				result += "\n\n你是否要运行：\n" + suggestions
			}
			return result
		}
	}
	return message
}

func localizeCLIHelp(cmd *cobra.Command) {
	// Cobra owns the help layout. Translate its fixed headings while preserving
	// its dynamic data, especially command names, aliases and flag names.
	if !chineseCLI {
		return
	}
	cmd.SetUsageTemplate(strings.NewReplacer(
		"Usage:", "用法：",
		" [command]", " [命令]",
		".UseLine", ".UseLine | brimChineseUsage",
		".LocalFlags.FlagUsages", ".LocalFlags.FlagUsages | brimChineseUsage",
		".InheritedFlags.FlagUsages", ".InheritedFlags.FlagUsages | brimChineseUsage",
		"Aliases:", "别名：",
		"Examples:", "示例：",
		"Available Commands:", "可用命令：",
		"Additional Commands:", "其他命令：",
		"Global Flags:", "全局选项：",
		"Flags:", "选项：",
		"Additional help topics:", "其他帮助主题：",
		"Use \"", "使用 \"",
		"\" for more information about a command.", "\" 查看命令详情。",
	).Replace(cmd.UsageTemplate()))
	cmd.InitDefaultHelpCmd()
	cmd.InitDefaultCompletionCmd()
	localizeCommandHelp(cmd)
}

func localizeCommandHelp(cmd *cobra.Command) {
	cmd.Short = cliText(cmd.Short)
	cmd.Long = cliText(cmd.Long)
	cmd.Example = cliText(cmd.Example)
	cmd.InitDefaultHelpFlag()
	localizeFlag := func(flag *pflag.Flag) { flag.Usage = cliText(flag.Usage) }
	cmd.LocalNonPersistentFlags().VisitAll(localizeFlag)
	cmd.PersistentFlags().VisitAll(localizeFlag)
	if flag := cmd.Flags().Lookup("help"); flag != nil {
		flag.Usage = "显示此命令的帮助"
	}
	for _, child := range cmd.Commands() {
		localizeCommandHelp(child)
	}
}

func init() {
	cobra.AddTemplateFunc("brimChineseUsage", strings.NewReplacer(
		" [flags]", " [选项]",
		" [command]", " [命令]",
		" (default ", " (默认值 ",
	).Replace)
}

func configureCLILanguage() {
	chineseCLI = selectChineseCLI(os.Getenv, systemPreferredLanguages)
}
