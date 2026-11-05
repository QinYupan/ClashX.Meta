<h1 align="center">
  <img src="https://github.com/MetaCubeX/mihomo/raw/Meta/Meta.png" alt="Clash" width="200">
  <br>
  ClashX Meta
  <br>
</h1>

基于 [Mihomo](https://wiki.metacubex.one/) 的 macOS 规则代理工具。

## 注意
- ClashX / ClashX Pro / ClashX Meta 只是一个代理工具，不提供任何代理服务器。如果服务器不可用，或遇到续费相关问题，请联系你的服务提供商。
- ClashX / ClashX Pro / ClashX Meta 目前没有官网。凡是声称是官方站点的，都是骗子。

## 功能

- Mihomo Core
- 支持 Tun 模式

## 安装

可以从 [Release](https://github.com/MetaCubeX/Clash.Meta/releases) 页面下载。

## 构建

- 安装 GH
  ```
  brew install gh
  ```

- 下载依赖
  ```
  bash install_dependency.sh
  ```

- 编译并运行。

### 本地定制构建

客户端基于官方稳定版 v1.4.47，当前本地构建号为 803，面向 Apple Silicon（arm64），内置 Mihomo v1.19.33 和 MetaCubeXD v1.273.1。
Debug 和 Release 的版本号保存在 Xcode 项目设置中；内核版本由 `ClashX/Info.plist` 的 `coreVersion` 标识。

复用已解析依赖的 DerivedData 目录构建：

```sh
xcodebuild -project ClashX.xcodeproj -scheme 'ClashX Meta' \
  -configuration Release -derivedDataPath "$DERIVED" \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
```

`DERIVED` 应指向已有的 Xcode 构建缓存目录。安装前须对生成的应用进行签名校验；退出、备份、替换和启动由安装脚本在同一次调用内连续完成。内置内核更新时须同步 `ClashProcess.metaCoreMd5`，否则启动校验会失败。定制客户端应关闭 Sparkle 自动更新。

将签名后的应用用 `ditto -c -k --sequesterRsrc --keepParent` 打包为 ZIP 后，执行：

```sh
bash scripts/install-local-release.sh --check "/path/to/ClashX Meta.zip"
bash scripts/install-local-release.sh --confirm-quit "/path/to/ClashX Meta.zip"
```

`--check` 仅解包并校验签名与发布版本。安装命令先在 `/Applications` 暂存应用，再退出旧客户端、保留带时间戳的备份、替换应用并启动。`--confirm-quit` 需要 Python 3 和 Peekaboo，仅自动确认 ClashX 自身的退出弹窗。整个安装事务由同一入口执行，失败时回滚；不要预先单独退出应用。客户端收到退出指令后先异步清理再真正退出，AppleEvent 会返回 `-128`，因此安装脚本忽略该回执并轮询等待进程退出；只有确认进程不存在才继续替换。默认控制接口 `127.0.0.1:9090` 必须在启动后返回 Mihomo v1.19.33，否则尝试恢复旧应用。恢复步骤失败时保留备份和暂存目录，并报告错误。安装会短暂中断代理，不会重启 macOS。

运行 `python3 scripts/test_install_local_release.py` 可在临时目录中验证安装及恢复失败流程；测试替换进程控制命令，不操作已安装的应用。

运行 `python3 scripts/test_proxy_benchmark.py --derived-data "$DERIVED"` 可验证订阅节点刷新后的分组关联、测速 URL 与状态码继承、响应缓存被替换后的测速参数，以及测速通知按策略组、URL 和节点隔离。测试直接编译生产模型、菜单测速参数和通知处理方法，复用已有 SwiftyJSON 构建产物，不启动应用或访问代理节点。添加 `--source-ref <本地提交>` 可对照修复前的行为。

## 配置

默认配置目录是 `$HOME/.config/clash.meta`

默认配置文件名是 `config.yaml`。你也可以使用自定义配置名，并在菜单的 `Config` 栏中切换配置。

更多细节请查看 [Mihomo wiki](https://wiki.metacubex.one/)。

## 进阶配置

### 修改 ClashX 端口

请修改 ClashX 生成的 `config.yaml`，不要修改你自己创建或下载的其他配置文件。自定义配置文件里的 `General` 相关设置会被忽略。修改后重新启动 ClashX 生效。

### 修改状态栏图标

把图标文件放到 `~/.config/clash.meta/menuImage.png`，然后重启 ClashX。

### 修改默认系统忽略列表

- 菜单 -> Config -> Setting -> Bypass proxy settings for these Hosts & Domains

### URL Schemes（可能不可用）

- 使用 URL Scheme 导入远程配置

  ```
  clash://install-config?url=http%3A%2F%2Fexample.com&name=example
  ```

- 使用 URL Scheme 重新加载当前配置

  ```
  clash://update-config
  ```

## FAQ

- Q: 如何获取外网 IP 的 shell 命令？  
  A: 点击 ClashX 菜单图标，然后按 `Option-Command-C`

## 关闭 ClashX 通知

1. 在系统设置中关闭 ClashX 的通知权限。
2. 在菜单栏 -> Config -> More Settings 中勾选减少通知。

注意：强烈不建议这么做，这可能导致 ClashX 的很多重要错误提醒无法显示。

## 全局快捷键
- 在菜单栏 -> Config -> More Config 中，自定义对应功能的快捷键。（需要 v1.2.6 之后的版本）
- 使用 AppleScript 设置，详情见 [全局快捷键](Shortcuts.md)
