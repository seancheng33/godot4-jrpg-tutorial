extends CanvasLayer
## 全屏黑幕：收到 EventBus.transition_fade 信号时淡出/淡入。
## 挂在 Main 下，切地图时遮住中间那一下硬切。

@onready var shade: ColorRect = $Shade

var _tween: Tween


func _ready() -> void:
	shade.visible = false
	shade.modulate.a = 0.0
	EventBus.transition_fade.connect(_on_transition_fade)


func _on_transition_fade(fade_out: bool) -> void:
	if _tween != null and _tween.is_running():
		_tween.kill()
	shade.visible = true
	_tween = create_tween()
	_tween.tween_property(shade, "modulate:a", 1.0 if fade_out else 0.0, 0.3)
	if not fade_out:
		_tween.tween_callback(func(): shade.visible = false)
