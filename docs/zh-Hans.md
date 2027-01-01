# Pear Review 5.4.3（130）

从 [Alin Lupascu 和贡献者维护的 Pearcleaner](https://github.com/alienator88/Pearcleaner/tree/7724df7111bff82ae243301cf701992ef05ecf19) 派生的非官方 macOS 应用。选择应用后可以核对关联文件，查看哪些位置无法读取，确认后再将所选文件移到废纸篓。原作者不负责这个分支的维护与支持。

> [!IMPORTANT]
> **本分支仅作非商业用途。** [原作者](https://github.com/alienator88/Pearcleaner/blob/7724df7111bff82ae243301cf701992ef05ecf19/README.md#license)明确禁止将 Pearcleaner 及其任何修改版变现，包括 Pear Review。本预览版免费提供。再分发时请随附[完整许可及 Commons Clause](../LICENSE.md)和[署名与修改声明](../NOTICE)。

## 在 Mac 上构建

需要完整版 Xcode、Git 和 Python 3.9 或更新版本。首次构建会下载三个锁定版本的 Swift 包，其中 Sparkle 包含预编译框架。应用的最低部署版本为 macOS 13，测试目标为 macOS 14。本地参考环境是 Apple 芯片、macOS 27.4 和 Xcode 27.3。

```sh
bash scripts/build-local.sh --check
bash scripts/build-local.sh --optimized
app="build/Optimized/Build/Products/Release/Pear Review.app"
open "$app"
```

产物仅供本机试用，采用临时签名，未做 Developer ID 分发签名或 Apple 公证。本机 Release 已启用强化运行时，主程序为载入 Sparkle 单独使用库验证例外。正式分发需使用同一开发者团队签名、移除该例外并完成公证。应用拥有独立的标识与设置，无需覆盖原版。构建脚本不会安装特权服务。部分受保护的操作仍可能触发 macOS 授权提示。

## 只读检查

```sh
app="build/Optimized/Build/Products/Release/Pear Review.app"
cli="$app/Contents/MacOS/Pearcleaner"
"$cli" list --summary --sensitivity strict "$app"
"$cli" list-orphaned --summary
```

- 向他人反馈时可用“仅复制统计”或 `--summary`。摘要省略路径、应用标识、时间和错误原文。分享前仍应检查数量信息。
- 对比两次扫描时，在“显示选项”中导出报告，或使用 `--json`。完整报告包含私人路径，可在本地用独立的 ScanCompare 查看。`--sizes` 会请求逻辑字节数，未测得的值不能当作零，也无法据此计算可释放空间。
- 退出码 2 表示扫描不完整。先核对权限问题、共享目录和仅凭名称命中的文件。报告里没有某项，并不能证明该文件不存在。
- 三个更改文件的命令均要求明确提供 `--apply`。操作前重新检查列表。应用不接受报告或外部链接作为删除授权。

## 测试与许可

完整验证运行 `bash scripts/ci.sh`。分支、标签和拉取请求使用 macOS 26 的 Intel 运行器。如需在 Apple 芯片上执行相同检查，可在 GitHub Actions 手动运行时选择 `macos-26` 或 `xcode-27`。Git 仓库需包含上游历史，解压的源码包会跳过历史校验。[报告格式](scan-report.md)及[版本变化](../CHANGELOG.md)列出兼容性和复测方法。

[第三方依赖的许可](../Licenses/)也随源码和应用一并提供。
