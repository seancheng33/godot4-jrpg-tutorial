# 开发说明

本文件是工程内部的开发约定，供跟着教程做的读者和后续维护者参考。教程正文只在 CSDN 与公众号发布，不在本仓库。

## 环境

- Godot 4.2.2 stable（GDScript）
- 渲染后端：GL Compatibility（2D 游戏兼容性最好）
- 素材生成：Pillow 程序化绘制，原创
- 音频：Kenney CC0 音频包
- 字体：Fusion Pixel 12px（SIL OFL 1.1）

## 目录约定

```
assets/images/tiles/        32x32 地图图块
assets/images/characters/   角色行走图，3 列(帧) x 4 行(方向)，每格 32x32
assets/images/monsters/     怪物行走图 + 战斗立绘
assets/images/items/        16x16 道具图标
assets/images/ui/           UI 九宫格
assets/audio/               音效（ogg）
assets/fonts/               像素中文字体 + 授权文件
scenes/world/               村庄、山洞等场景
scenes/battle/              战斗场景
scenes/ui/                  各类 UI 场景
scripts/entities/           玩家、NPC、怪物
scripts/systems/            战斗、任务、背包、存档系统
scripts/ui/                 UI 脚本
data/                       JSON 数据表（对话、道具、技能、怪物）
```

## 素材规格

- 图块 32×32，导入时过滤模式设为 Nearest，Mipmap 关闭
- 角色行走图每格 32×32，一张 96×128（3 帧 × 4 方向）
- 战斗立绘 64×64，Boss 96×96
- 道具图标 16×16
- 像素字体按 12px 整数倍渲染才清晰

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

山洞传出怪声，村民不敢进山。村长委托小勇者进洞调查，清掉挡路的史莱姆、蝙蝠、骷髅兵，击败深处的石像守卫，捡起它掉落的「怪物的角」，回村交给村长完成委托。

三种怪分别覆盖血量、速度、防御三个教学维度：
- 史莱姆：血低攻低，最基础的战斗循环
- 蝙蝠：速度快，教行动顺序
- 骷髅兵：防高攻高，教防御属性
- Boss 石像守卫：大血量，教补给管理

## Git 约定

每篇教程对应一个 tag：`v0.01` 至 `v0.32`。读者 checkout 到某个 tag 即可看到那篇教程做完的状态。

```bash
git tag -l
git checkout v0.06
```

## 授权

见 `assets/LICENSE.md`。代码 MIT，素材原创，音频 CC0，字体 OFL 1.1。
