# 开发说明

本文件是工程内部的开发约定，供后续维护者参考。教程正文与连载大纲在 `tutorial` 分支，不在本仓库的 `main` 分支。

## 环境

- Godot 4.2.2 stable（GDScript）
- 渲染后端：GL Compatibility（2D 游戏兼容性最好）
- 素材生成：Pillow 程序化绘制，原创
- 音频：Kenney CC0 音频包
- 字体：Fusion Pixel 12px（SIL OFL 1.1），主题字号 24px
- 逻辑视口：1152×648（`window/size/viewport_*`），起始窗口同尺寸
- 缩放：`stretch/mode=viewport`、`aspect=expand`、`scale_mode=fractional`；
  窗口模式支持 1080P 及以下任意尺寸，全屏时在大屏上等比放大不拉伸
- 纹理过滤：项目默认 Nearest（`default_texture_filter=0`），像素边缘保持锐利

## 目录约定

```
assets/images/tiles/        64x64 地图图块
assets/images/characters/   角色行走图，3 列(帧) x 4 行(方向)，每格 64x64
assets/images/monsters/     怪物行走图 + 战斗立绘（立绘 128x128，Boss 192x192）
assets/images/items/        64x64 道具图标
assets/images/ui/           UI 九宫格
assets/audio/               音效（ogg）
assets/fonts/               像素中文字体 + 授权文件
scenes/world/               村庄、山洞等场景（标准 TileMap，可在编辑器里手绘）
scenes/entities/            主角、NPC、怪物、传送点等可复用实体场景
scenes/battle/              战斗场景
scenes/ui/                  各类 UI 场景
assets/tilesets/            TileSet 资源（30 种 64×64 图块，物块带碰撞；末尾三种为二层专用）
tools/                      地图生成器（开发期一次性脚本）
scripts/entities/           玩家、NPC、怪物
scripts/systems/            战斗、任务、背包、存档系统
scripts/ui/                 UI 脚本
data/                       JSON 数据表（对话、道具、技能、怪物）
```

## 素材规格

源图按像素单位绘制后统一 NEAREST 放大 2 倍，以适配 1152×648 逻辑视口（一屏约 18×10 格）：

- 图块 64×64（原 32×32），Mipmap 关闭，过滤 Nearest
- 角色行走图每格 64×64，一张 192×256（3 帧 × 4 方向）
- 战斗立绘 128×128（原 64×64），Boss 192×192（原 96×96）
- 道具图标 64×64（原 16×16，放大 4 倍；比其他素材多放一倍，背包格子里更清楚）
- UI 九宫格 192×192（原 96×96）
- 像素字体源 12px，Theme 字号设为 24px（2 倍），随视口整体缩放

## 配色（经典冒险）

| 用途 | 色值 |
|---|---|
| 草地 | `#6AB04C` |
| 石板路 | `#B8A888` |
| 屋顶 | `#E15A4F` |
| 墙面 | `#F0EAD6` |
| 洞壁 | `#5C6B7A` |
| 强调色（主角/魔法） | `#3498DB` |

## 剧情主线

山洞传出怪声，村民不敢进山。村长委托小勇者进洞调查，可在村里招募魔法师小玲同行；
下到山洞第二层击败骷髅王，从宝箱取回「古老的遗物」，回村交给村长交差。战败会在旅馆醒来、状态全满，复活点可反复设置。交差后村长会说明本章完结并预告后续章节。

怪物覆盖三个教学维度：史莱姆（血低攻低）、蝙蝠（速度快）、骷髅兵（防高攻高）、Boss 骷髅王（大血量带跟班）。

## 当前实现进度

- ✅ 主角四方向格子行走（只走上下左右、无斜向）、相机跟随、鼠标点地自动寻路、四态互斥（探索/对话/战斗/菜单）
- ✅ 村庄 + 山洞两层 + 大地图（2×2 村落缩影、水塘树丛、村民 NPC、守卫指路），传送点跨图确认 + 淡入淡出
- ✅ 双人队伍（战士 + 魔法师）回合制战斗：敌我速度混排、三套独立数值、六槽装备、按职业区分装备、
  技能购买后手动装备到固定技能位、中毒/麻痹/虚弱状态、弱点/暴击/伤害浮动、敌人技能次数上限、
  自动战斗智能用药、可见怪 60 秒重生
- ✅ 对话数据驱动、村长四态分支、任务旗标、交差结算与通关钩子
- ✅ 背包、四家独立商店（道具/武器/防具/魔法，整单结算 + 出售）、FF3 风格七页主菜单、自动档 + 九手动槽存读档
- ✅ 系统设置（音量/战斗速度/动画/全屏/改键）、四首程序化 BGM、Kenney 音效

### 地图怎么来的

`tools/generate_maps.tscn` 是开发期脚本，用 Godot API 生成 `assets/tilesets/world.tres`
和全部地图场景（村庄、山洞两层、大地图、各室内店）。生成出来的 `.tscn` 是标准 TileMap，
后续在编辑器里直接手绘即可，不依赖生成器。新图块只在 `TILE_FILES` 末尾追加以保持 source_id 稳定。

想重新生成：

```bash
Godot4 --headless --path . res://tools/generate_maps.tscn --quit-after 60
```

### 战斗回程的一个坑

切进战斗场景时 `GameState.current_scene` 会被写成战斗场景路径，所以战斗结束不能
用它当回程目标。主控制器另外用 `_current_field` 记住进战斗前的地图。

## 授权

见 `assets/LICENSE.md`。代码 MIT，素材原创，音频 CC0，字体 OFL 1.1。
