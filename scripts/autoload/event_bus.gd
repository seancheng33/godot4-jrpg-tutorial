extends Node
## 全局信号总线。
## 各场景只认识 EventBus，不直接认识彼此，避免场景之间互相持有引用。

## 请求进入战斗：monster_id 是 monsters.json 里的键
signal battle_requested(monster_id: String)
## 战斗结束：victory 是否胜利，reward 是奖励字典
signal battle_finished(victory: bool, reward: Dictionary)
## 请求显示对话：dialogue_id 是 dialogues.json 里的键
signal dialogue_requested(dialogue_id: String)
## 对话关闭
signal dialogue_closed()
## 请求打开商店（由商店 NPC 发出）
signal shop_requested(shop_id: String)
## 全局游戏状态切换（探索/对话/战斗/菜单）
signal state_changed(new_state: int, old_state: int)
## 任务状态变更：quest_id, 新状态
signal quest_changed(quest_id: String, new_state: int)
## 背包物品变更
signal inventory_changed()
## 玩家数值变更（血量/等级/金币等）
signal player_stats_changed()
## 请求切换地图场景：path 是场景路径，spawn 是主角落点
signal scene_change_requested(path: String, spawn: Vector2)
## 跨图传送前的确认弹窗：由洞口/楼梯发出，DialogueBox 接管显示
signal teleport_confirm_requested(text: String, target_scene: String, spawn: Vector2)
## 玩家在确认框选了「取消」：通知发出请求的传送点解除锁定
signal teleport_confirm_cancelled()
## 转场动画：true 淡出遮黑，false 淡入显画面
signal transition_fade(fade_out: bool)
## 迷宫机关触发：flag_key 对应的暗墙/隐藏通路随之开启
signal secret_revealed(flag_key: String)
## 通用提示文字（战斗飘字、获得物品等）
signal toast(text: String)
