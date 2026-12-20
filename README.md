# Kazumi VR

Kazumi VR 是基于 [Predidit/Kazumi](https://github.com/Predidit/Kazumi) 再开发的 Quest 3 版本。番剧浏览、播放源搜索和播放流程与原版基本相同。

Meta Quest 可直接运行 Android 2D 应用，但系统窗口的摆放和交互不适合长时间观影。本项目使用空间窗口呈现 Kazumi，并针对 Quest 手柄、荧幕调整、悬浮弹幕和观看环境进行了适配。Kazumi VR 与原版 2D Kazumi 可以同时安装和使用。

## 版本与更新渠道

正式版代码位于 `Quest3-vr`，测试版代码位于 `Beta-Channel`。默认只检查正式版。可在「设置 → 更新设置 → 检查测试版更新」中加入测试版，启动检查和「关于」里的手动检查都会使用这项设置。测试版更新更频繁，可能包含尚不稳定的实验功能。关闭此选项不会自动降级。

版本号依次表示大版本、小版本和测试构建序号。测试版带有 `-beta` 后缀。例如，`V1.0.1-beta` 是 `V1.0.0` 之后的第一个测试构建，`V1.3.4` 表示基于 `V1.2.4-beta` 构建的正式版。

## 基本使用

打开番剧页面并点击「开始观看」，从搜索结果中选择播放源，再选择条目播放。播放器的原有控件保留。选集、评论和番剧资料可以打开为悬浮窗口。

主荧幕默认开启彩色透视，初始观看距离为 2.4 米。首次使用需在「设置 → 规则管理」中添加播放规则。

## 手柄操作

<img src="assets/readme/01_trigger_a.gif" width="320" align="left" alt="Quest Touch Plus 扳机和 A 键">

扳机或 A 键执行点击，用于打开按钮和选择窗口控件。

<br clear="left">

<img src="assets/readme/02_thumbstick_double.gif" width="320" align="left" alt="Quest Touch Plus 摇杆中键">

双击任一摇杆中键，将视线和主荧幕位置回正。

<br clear="left">

<img src="assets/readme/03_b_button.gif" width="320" align="left" alt="Quest Touch Plus B 键">

B 键返回指针当前悬停窗口的上一页。

<br clear="left">

<img src="assets/readme/04_window_rotation.gif" width="320" align="left" alt="按住侧键旋转窗口">

按住手柄侧键并转动手柄，可绕窗口中心旋转荧幕。

<br clear="left">

<img src="assets/readme/05_screen_distance.gif" width="320" align="left" alt="按住侧键调整荧幕距离">

按住侧键并前后推摇杆，将荧幕移近或推远。

<br clear="left">

<img src="assets/readme/06_uniform_scale.gif" width="320" align="left" alt="按住侧键等比缩放荧幕">

按住侧键并左右推摇杆，等比缩放荧幕。

<br clear="left">

<img src="assets/readme/07_free_resize.gif" width="320" align="left" alt="拖动窗口角落自由调整宽高">

将指针悬停在角落调整柄，按下扳机或 A 键后拖动，可分别调整荧幕宽度和高度。

<br clear="left">

<img src="assets/readme/08_yaw.gif" width="320" align="left" alt="拖动窗口左右边缘调整 Yaw">

将指针悬停在荧幕左右边缘的调整柄，按下扳机或 A 键后拖动，可调整 Yaw。

<br clear="left">

<img src="assets/readme/09_pitch.gif" width="320" align="left" alt="拖动窗口上下边缘调整 Pitch">

将指针悬停在荧幕上下边缘的调整柄，按下扳机或 A 键后拖动，可调整 Pitch。

<br clear="left">

## 悬浮窗口

悬浮窗口依次放置在主荧幕右侧、左侧、上侧和下侧，并向观看者内转约 30°。每个窗口可以单独移动、调整和关闭。同一类面板重复打开时会复用已有窗口。最多同时显示四个，打开第五个会关闭最早打开的窗口。

![悬浮窗口从主荧幕旁展开](assets/readme/10_floating_windows.gif)

- **播放源搜索** 点击「开始观看」后打开并立即检索。选择来源和条目后进入原有播放流程。
- **选集与评论** 点击播放器的选集按钮后打开，创建页面时加载评论。切换标签时保留页面和评论内容，关闭窗口后释放。
- **番剧资料** 点击播放标题后打开，显示概览、吐槽、角色、关联作品和制作人员。
- **弹幕设置** 从播放器菜单打开，可切换悬浮弹幕或画面内弹幕，并调整弹幕距离。
- **超分辨率** 从播放器菜单打开，可设置 Anime4K。Quest 性能有限，不建议开启。

新窗口中的搜索和资料仍使用 Kazumi 原有功能。

## 悬浮弹幕

![弹幕在荧幕前方滚动并淡入淡出](assets/readme/11_floating_danmaku.gif)

悬浮弹幕显示在播放荧幕前方的空间里，从荧幕右侧之外进入，向左滚动并越过荧幕左侧。弹幕在进出视野时渐入渐出。弹幕设置中的前移距离按百分比调节，0% 与荧幕重合，100% 前移 40 厘米。

## 观看环境

播放时可从「更多选项 → 空间设置」切换彩色透视、暗场、内置全景或选择自定义全景。播放之外，也可以从「设置 → 观看环境」切换，背景会应用到当前空间窗口。

内置全景可离线使用。三张背景均缩放至 4096 × 2048 并调暗，原图来自 Poly Haven，采用 [CC0 许可](https://polyhaven.com/license)。

- 湖畔星夜，Greg Zaal 摄影，Jarod Guest 后期，[Lakeside Night](https://polyhaven.com/a/lakeside_night)
- 山湖暮色，Greg Zaal 摄影，Jarod Guest 后期，[Qwantani Dusk 1](https://polyhaven.com/a/qwantani_dusk_1)
- 林间小径，Greg Zaal，[Monk's Forest](https://polyhaven.com/a/monks_forest)

自定义全景支持 JPG、PNG 和 WebP 图片。

## 使用原版 Kazumi 的下载

Kazumi VR 可以直接读取原版 2D Kazumi 下载的剧集。打开「我的 → 离线下载 → 原版 Kazumi」，选择番剧和剧集即可播放。应用会查找原版下载目录，也可以通过「选择目录」指定包含番剧文件夹的上级目录。原版新增下载后，刷新列表即可查看。

该页面仅读取原版下载内容，支持 video.mp4 和 playlist.m3u8。Kazumi VR 自己的下载仍在「VR 下载」中管理。两个版本使用不同的应用包名，可以共存。

## 上游项目与致谢

感谢 [Kazumi](https://github.com/Predidit/Kazumi) 作者及[所有贡献者](https://github.com/Predidit/Kazumi/graphs/contributors)。本项目沿用上游的 Flutter 界面、播放流程和规则支持，并使用 Meta Spatial SDK 实现空间窗口与 Quest 手柄交互。

- 播放与画质：[media-kit](https://github.com/media-kit/media-kit)、[avbuild](https://github.com/wang-bin/avbuild)、[Anime4K](https://github.com/bloc97/Anime4K)
- 番剧资料与识别：[Bangumi](https://bangumi.tv/)、[trace.moe](https://trace.moe)
- 弹幕与同步播放：上游项目使用[弹弹play](https://www.dandanplay.com/)和 [Syncplay](https://github.com/Syncplay/syncplay)
- 规则与存储：[XPathSelector](https://github.com/simonkimi/xpath_selector)、[Hive](https://github.com/isar/hive)
- 开发参考：[Kazumi 规则仓库](https://github.com/Predidit/KazumiRules)、[规则开发文档](https://kazumi.app/docs/rules/develop-rules)、[上游贡献指引](static/doc/CONTRIBUTING.md)

## 许可与美术资源

代码采用 [GNU 通用公共许可证第 3 版](LICENSE)。项目图标版权归原作者 [Yuquanaaa](https://www.pixiv.net/users/66219277) 所有。上游项目已获授权使用该图标。未经原作者明确授权，不得擅自使用、复制、修改或分发。[图标原作](https://www.pixiv.net/artworks/116666979)

项目内嵌的 [Mi Sans](https://hyperos.mi.com/font/zh/details/sc/) 字体由 [Xiaomi](https://www.mi.com/index.html) 开发并拥有版权。操作示意使用 WebXR Input Profiles Assets 项目的 Quest Touch Plus 控制器模型及 Three.js，授权和来源见[第三方资源说明](tools/readme_animation/THIRD_PARTY_NOTICES.md)。

## 免责声明

本项目基于 GNU 通用公共许可证第 3 版（GPL-3.0）授权。作者和贡献者不对软件的适用性、可靠性或准确性作出明示或暗示的保证。在法律允许的范围内，作者和贡献者不承担因使用软件产生的直接或间接损失。

使用本项目需遵守所在地法律法规，不得侵犯第三方知识产权。因使用本项目产生的数据和缓存应在 24 小时内清除，超出 24 小时的使用需获得相关权利人的授权。

## 隐私政策

本项目不收集用户数据，也不使用遥测组件。
