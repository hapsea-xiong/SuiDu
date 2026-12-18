<p align="center">
  <img src="Assets.xcassets/AppIcon.appiconset/Icon.png" width="100" height="100" alt="随读猫咪提词器图标">
</p>
<h1 align="center">随读 · SuiDu</h1>
<p align="center"><strong>把稿子放在镜头旁，像和朋友聊天一样拍口播。</strong></p>
<p align="center">iPhone · iOS 16+　｜　SwiftUI　｜　无需注册　｜　MIT 开源</p>
<p align="center">
  <a href="INSTALL.md"><strong>中文安装教程</strong></a>　·　
  <a href="#下载源码">下载源码</a>　·　
  <a href="FAQ.md">常见问题</a>　·　
  <a href="CHANGELOG.md">版本记录</a>
</p>

<p align="center">
  <a href="docs/images/editor.png"><img src="docs/images/editor.png" width="31%" alt="文稿编辑，支持粘贴、字数统计和本机自动保存"></a>
  <a href="docs/images/trial.gif"><img src="docs/images/trial.gif" width="31%" alt="匀速试读动图，每秒四字，当前行黄色高亮并随文稿向上滚动"></a>
  <a href="docs/images/controls.png"><img src="docs/images/controls.png" width="31%" alt="拍摄设置，包含九宫格、水平仪、字号、背景透明度和匀速语速"></a>
</p>
<p align="center"><b>写稿</b>　·　<b>匀速试读 GIF</b>　·　<b>调整设置</b></p>
<p align="center"><a href="docs/images/camera.png">查看智能跟读预览截图</a>　·　<a href="docs/images/trial.gif">放大观看 8 秒演示</a></p>

> 截图和动图来自 iOS 模拟器。人物背景由 AI 生成，文稿为虚构示例。中间动图展示应用的匀速滚动效果，智能跟读需要在真机上使用麦克风体验。

## 选一种适合你的读稿方式

**停顿多，想按自己的节奏讲？** 选「智能跟读」。随读在设备上识别普通话，把你说的内容与稿子匹配。读到哪里，黄色高亮就跟到哪里。设备不支持本机识别时，可以切换到匀速模式。

**想把视频控制在一分钟内？** 选「匀速滚动」。例如 240 字的口播稿，先把语速设为 240 字/分，点「试读」练一遍，再根据停顿和换气调整。试读不会录像。

| 想做什么 | 怎么操作 |
| --- | --- |
| 少背几遍稿 | 粘贴文稿，查看字数。当前文稿会自动保存在本机。 |
| 把文字移到镜头附近 | 拖提词框底部横条调整高度，拖文字回到想重读的位置。 |
| 看清文字，也看清构图 | 点齿轮调字号和背景透明度，按需打开九宫格、水平仪。 |
| 拍一条干净的成片 | 点红色录像键，倒计时结束后开讲。提词和构图辅助线不会写入视频。 |

## 下载源码

**[第一次安装？按中文教程一步步安装 →](INSTALL.md)**

想让 WorkBuddy 帮你安装？打开 [WorkBuddy 安装任务单](WORKBUDDY.md)，点右上角的 **Download raw file** 下载文件，作为附件发给 Mac 上的 WorkBuddy，再发送任务单开头的那句话。密码和验证码只在 Apple 系统界面输入。

1. 在仓库首页点 **Code → Download ZIP**，或进入 **Releases → v1.9.1 → Source code (zip)** 下载固定版本。
2. 在 Mac 上解压，双击蓝色的 `Prompt.xcodeproj`。用自己的 Apple 账户登录 Xcode，选择个人团队，修改 Bundle Identifier。
3. 连接 iPhone，选中自己的手机，按 **⌘R** 编译安装。遇到签名或信任问题，请看 [常见问题](FAQ.md)。

仓库只提供源码。安装需要 Mac、Xcode 和 iOS 16 或更新版本的 iPhone。免费个人团队的签名通常 7 天有效，[到期后可以用原工程重新签名](INSTALL.md#到期与更新)。不提供 IPA、共享证书或代签服务。

## 拍完以后

停止录像后，等到「已保存到相册」再退出。若提示视频保留在本机，请打开「文件 → 浏览 → 我的 iPhone → 随读」找回录像。卸载前请先备份文稿和视频。

文稿和设置保存在本机。应用不会将文稿、语音或视频发送至开发者服务器。相册与设备备份是否同步到云端取决于你的系统设置。分享问题截图前，请遮住私人文稿、账户信息和设备编号。

## 源码导航

工程无第三方依赖，可直接使用 Xcode 打开。

| 文件 | 内容 |
| --- | --- |
| [Prompt.swift](Prompt.swift) | 文稿编辑、提词框、拍摄设置和相册回放 |
| [Camera.swift](Camera.swift) | 镜头控制、录音、设备端语音识别和视频保存 |
| [Match.swift](Match.swift) | 文稿分行、语音匹配和滚动 |

## 参与贡献

`main` 是默认主分支，供大家下载稳定源码。`master` 用于接收社区改动。

1. Fork 本仓库，从上游的 `master` 创建自己的功能分支。
2. 发起 Pull Request 时，把目标仓库选为 `hapsea-xiong/SuiDu`，将 **base** 切换到 **`master`**。请说明改动和测试结果，提交前移除个人签名信息。
3. 维护者审核后合并到 `master`，验证通过后再合并到 `main`。

## 许可

采用 [MIT 许可证](LICENSE)。允许个人或商业使用、修改和再分发。分发本软件或其实质性部分时，请保留版权声明和许可声明。
