class_name ScenePaths
extends RefCounted
## 场景路径集中管理：换图/改目录只改这一处，教程讲解也有统一口径。
## 用 class_name 全局类而非 autoload，便于在 const 声明里编译期引用。

const SCENE_MAIN := "res://scenes/main.tscn"
const SCENE_TITLE := "res://scenes/ui/title_screen.tscn"
const SCENE_VILLAGE := "res://scenes/world/village.tscn"
const SCENE_WORLD_MAP := "res://scenes/world/world_map.tscn"
const SCENE_CAVE := "res://scenes/world/cave.tscn"
const SCENE_CAVE_B2 := "res://scenes/world/cave_b2.tscn"
const SCENE_BATTLE := "res://scenes/battle/battle.tscn"
const SCENE_INN := "res://scenes/world/house_inn.tscn"
