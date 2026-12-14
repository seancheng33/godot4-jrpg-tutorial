# 素材授权说明

本仓库 `assets/` 下所有素材均可自由使用，授权分三类，逐条说明如下。

## 1. 图片素材：本项目原创

`assets/images/` 下的全部 PNG（地图图块、角色行走图、怪物立绘、道具图标、UI 九宫格）均由本项目使用 Pillow 程序化绘制生成，无第三方素材来源。

授权：随本仓库代码一并采用 MIT License，可用于个人及商业项目，无需署名。

配色方案（经典冒险）为本教程自行设计。

## 2. 音频素材：Kenney CC0

`assets/audio/` 下的 OGG 音效来自 Kenney（kenney.nl），采用 **Creative Commons Zero (CC0 1.0)** 授权，允许个人与商业使用，无需署名。每个包的原始授权文件已一并保留为 `LICENSE_<包名>.txt`。

| 文件前缀 | 来源包 | 原始页面 |
|---|---|---|
| `step_grass` `door_open` `door_close` `book_open` `coin` `knife` | RPG Audio | https://kenney.nl/assets/rpg-audio |
| `hit_soft` `hit_metal` `hit_punch` | Impact Sounds | https://kenney.nl/assets/impact-sounds |
| `menu_click` `menu_confirm` `menu_cancel` `menu_error` | Interface Sounds | https://kenney.nl/assets/interface-sounds |
| `victory` `levelup` `defeat` | Music Jingles | https://kenney.nl/assets/music-jingles |

Kenney 官方授权原文（摘自支持页）：

> All game assets on the asset pages are public domain licensed (CC0). You're free to use them, even in commercial projects. Attribution is not required.

## 3. 字体：MiSans 与 Fusion Pixel

工程用到两款中文字体，各有独立许可。

**MiSans**（全局主题实际使用）：项目 `theme.tres` 的默认字体，24px。小米开源字体，允许个人与企业免费商用，无需授权费用，不得单独出售字体文件或用于违法用途。版权归 Xiaomi Inc.，授权原文见 `assets/fonts/MISANS-LICENSE.txt`。

**Fusion Pixel Font / 缝合像素字体**（备用像素字体）：采用 **SIL Open Font License 1.1** 授权，允许商用、修改与再分发，需保留字体名称「Fusion Pixel」。项目主页 https://github.com/TakWolf/fusion-pixel-font ，授权原文见 `assets/fonts/OFL.txt`。

## 清理记录

工程初期曾放入一批 RPG Maker 默认素材，因其授权不允许在非 RPG Maker 引擎及公开再分发场景中使用，已由原创素材替换并清除。当前 `assets/` 内不存在该批素材。
