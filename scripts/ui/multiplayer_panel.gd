class_name MultiplayerPanel
extends CanvasLayer
## 联机界面（大厅 + 房间 + 聊天 + 远程玩家管理，内部持有 MultiplayerClient）。
## 集成方只需：add_child(panel) + 连接 room_entered/room_left（可选 ui_clicked
## 接点击音）+ 每帧 panel.report_local_state(state_dict) 上报本地状态 +
## panel.set_remote_parent(node3d) 指定远程玩家挂载父节点（不设则挂当前场景）。
## 主菜单「联机」按钮调 show_panel() 打开大厅；已在房间时游戏内左上角有
## 房间小条（房间码+人数，点开面板）与底部聊天条，hide_panel() 只收面板不断开。
## layer=18：盖住主菜单(15)，低于设置面板(20)。process_mode=ALWAYS：
## 暂停树时面板与内部客户端仍工作（重连/收包不断）。
## 昵称/校服/性别持久化到 user://multiplayer.cfg [player]，与服务器地址同文件。
## 进房间必须设置昵称：创建/加入前强制校验（必填、2-12 字、基础敏感词拦截，
## 规则在 MultiplayerClient.validate_nickname），不合法禁止并在状态行提示+聚焦输入框；
## 上次昵称本地保存预填（首次随机学生名）。服务器重名加后缀后以服务器下发
## 昵称为准，同步更新玩家列表、自己名牌与输入框。
## 自己头顶名牌：大厅开关（持久化 [player] show_self_nameplate，默认开），
## 第三人称可见；集成方 set_local_player(player) 后名牌挂玩家头顶，
## 未设置时按 report_local_state 的位置跟随。第一人称集成方可临时
## set_self_nameplate_visible(false)（不改持久化设置）。
## 远程玩家：welcome/join 自动生成 RemotePlayer，leave/断开自动清除，
## state/chat 按 id 分发（未知 id 的 state 也生成占位玩家防漏人）。
## 聊天自显：发送即上屏并记时间，服务器若回显给发送者则去重不重复显示。
## 断线重连（客户端持续退避重试）：状态行实时显示第几次+倒计时，
## 「立即重试」按钮重置退避马上重连，「取消重连」主动退出；
## 面板收起时游戏内浮字常驻提示重连中，并转发 reconnecting 信号
## 供集成方做游戏内提示。重连成功按 welcome 列表全量重建远程玩家
## 并立即补报当前位置。

signal room_entered(room_code: String, self_id: String) ## 首次进入房间（重连成功不重复发）
signal room_left ## 主动退出 / 加入被拒后房间已清理（意外断线持续重连，不发此信号）
signal reconnecting(attempt: int, delay_sec: float) ## 转发断线重连排定（第几次/几秒后），集成方做游戏内提示
signal player_joined(info: Dictionary) ## 转发 MultiplayerClient.player_joined
signal player_left(id: String) ## 转发 MultiplayerClient.player_left
signal chat_received(id: String, player_name: String, text: String) ## 转发（含自己回显）
signal multiplayer_error(message: String) ## 转发错误提示（面板状态行同时显示）
signal ui_clicked ## 任一按钮按下（集成方播 UI 点击音）

const CONFIG_PATH := "user://multiplayer.cfg"
const SURNAMES: Array[String] = ["王", "李", "张", "刘", "陈", "杨", "赵", "周",
	"吴", "徐", "孙", "胡", "朱", "高", "林", "何", "郭", "马", "罗", "梁"]
const GIVEN_NAMES: Array[String] = ["子涵", "欣怡", "浩然", "雨泽", "一诺", "子轩",
	"梓萱", "宇航", "欣妍", "子墨", "思远", "嘉琪", "天宇", "若曦", "明轩",
	"诗涵", "俊杰", "雨桐", "文博", "晓彤", "志强", "春梅", "建军", "小雪"]

var _client: MultiplayerClient
var _remote_parent: Node3D
var _remotes: Dictionary = {} # id(String) -> RemotePlayer
var _in_room: bool = false
var _room_code: String = ""
var _self_id: String = ""
var _last_own_chat: String = ""
var _last_own_chat_msec: int = -100000
var _reconnecting: bool = false # 断线重连流程中（状态行倒计时/重试按钮/游戏内浮字）
var _reconnect_attempt: int = 0
var _last_room_code: String = "" # 最近目标房间码（加入被拒等失败后「立即重试」重新加入用）
var _last_local_state: Dictionary = {} # 最近上报的本地状态（重连恢复后立即补报）
var _has_last_local_state: bool = false

# 界面节点
var _root: Control # 全屏遮罩 + 居中面板
var _panel: PanelContainer
var _lobby_box: VBoxContainer
var _room_box: VBoxContainer
var _name_edit: LineEdit
var _uniform_option: OptionButton
var _sex_option: OptionButton
var _code_edit: LineEdit
var _room_list_box: VBoxContainer
var _room_list_hint: Label
var _status_label: Label
var _retry_row: HBoxContainer # 重连中/失败时显示：立即重试 + 取消重连
var _retry_button: Button
var _room_title_label: Label
var _player_list_label: Label
var _chat_log: RichTextLabel
var _chat_edit: LineEdit
var _mini_bar: HBoxContainer # 游戏内小条：房间按钮 + 聊天输入
var _mini_room_button: Button
var _mini_chat_edit: LineEdit
var _toast_label: Label # 游戏内最近一条聊天浮字
var _toast_left: float = 0.0
var _self_name_check: CheckBox
var _show_self_nameplate: bool = true # 持久化设置
var _self_nameplate_forced_hidden: bool = false # 集成方临时隐藏（第一人称）
var _local_player: Node3D
var _self_label: Label3D
var _last_local_pos: Vector3 = Vector3.ZERO
var _has_local_pos: bool = false

func _init() -> void:
	layer = 18
	process_mode = Node.PROCESS_MODE_ALWAYS
	_client = MultiplayerClient.new()
	_client.name = "MultiplayerClient"
	add_child(_client)
	_build()
	_load_identity()
	_refresh_view()

func _ready() -> void:
	_client.connected.connect(_on_client_connected)
	_client.player_joined.connect(_on_client_player_joined)
	_client.player_left.connect(_on_client_player_left)
	_client.state_received.connect(_on_client_state)
	_client.chat_received.connect(_on_client_chat)
	_client.disconnected.connect(_on_client_disconnected)
	_client.error.connect(_on_client_error)
	_client.room_list_received.connect(_on_room_list_received)
	_client.reconnecting.connect(_on_client_reconnecting)
	_client.self_name_updated.connect(_on_self_name_updated)
	get_viewport().size_changed.connect(_apply_layout)
	_apply_layout()

func _process(delta: float) -> void:
	_update_self_nameplate()
	if _reconnecting:
		# 状态行实时倒计时（退避等待时）；正在建连时 delay_left=-1，
		# 保持「正在重连」文案不刷。游戏内浮字常驻（不走 _toast_left 计时）。
		var delay_left := _client.get_reconnect_delay_left()
		if delay_left >= 0.0:
			_set_status("连接中断，%.1f 秒后第 %d 次重连…（可点立即重试）"
				% [delay_left, _reconnect_attempt])
		if not _root.visible:
			_toast_label.text = "连接中断，正在重连（第 %d 次）…" % maxi(_reconnect_attempt, 1)
			_toast_label.visible = true
	elif _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0:
			_toast_label.visible = false

# ---------- 集成方 API ----------

## 打开联机面板（大厅或当前房间页）。打开时若不在房间自动刷新一次房间列表。
func show_panel() -> void:
	_root.visible = true
	_refresh_view()
	if not _in_room and not _reconnecting:
		_client.fetch_room_list()

## 收起面板（不断开房间，游戏内小条继续显示）。
func hide_panel() -> void:
	_root.visible = false
	_refresh_view()

func is_open() -> bool:
	return _root.visible

func is_in_room() -> bool:
	return _in_room

func get_room_code() -> String:
	return _room_code

## 是否正在打字（聊天/昵称/房间码输入框聚焦）——集成方据此关玩家键盘输入。
func is_typing() -> bool:
	for edit: LineEdit in [_name_edit, _code_edit, _chat_edit, _mini_chat_edit]:
		if edit != null and edit.has_focus():
			return true
	return false

## 安卓返回键/Esc：面板打开时收起并返回 true（已消费），否则 false 交集成方。
func handle_back() -> bool:
	if _root.visible:
		ui_clicked.emit()
		hide_panel()
		return true
	return false

## 指定远程玩家挂载的 3D 父节点（如 main 的世界根）。已生成的会一并迁移。
## 不调用时默认挂 get_tree().current_scene。
func set_remote_parent(parent: Node3D) -> void:
	_remote_parent = parent
	if parent == null:
		return
	for id: String in _remotes:
		var remote := _remotes[id] as RemotePlayer
		if is_instance_valid(remote) and remote.get_parent() != parent:
			remote.reparent(parent, false)

## 指定本地玩家节点，自己名牌挂其头顶（y+2.02）随玩家移动。
## 不调用时名牌按 report_local_state 上报位置跟随（挂远程玩家父节点/当前场景）。
func set_local_player(player: Node3D) -> void:
	_local_player = player
	if _self_label != null and is_instance_valid(_self_label):
		_self_label.queue_free()
		_self_label = null
	_update_self_nameplate()

## 自己名牌开关（持久化设置，与大厅勾选框同步）。
func set_show_self_nameplate(show: bool) -> void:
	_show_self_nameplate = show
	if _self_name_check != null:
		_self_name_check.set_pressed_no_signal(show)
	_save_identity()
	_update_self_nameplate()

func get_show_self_nameplate() -> bool:
	return _show_self_nameplate

## 临时显隐自己名牌（第一人称时集成方调，不改持久化设置）。
func set_self_nameplate_visible(visible_now: bool) -> void:
	_self_nameplate_forced_hidden = not visible_now
	_update_self_nameplate()

## 每帧上报本地状态（内部客户端 10Hz 限频，不在房间时自动忽略）。
## state 字段见 MultiplayerClient.send_state / scripts/net/README.md 示例。
func report_local_state(state: Dictionary) -> void:
	_last_local_state = state.duplicate() # 重连恢复后立即补报当前位置用
	_has_last_local_state = true
	if state.get("pos") is Vector3:
		_last_local_pos = state["pos"]
		_has_local_pos = true
	elif state.get("p") is Array and (state["p"] as Array).size() >= 3:
		var arr := state["p"] as Array
		_last_local_pos = Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
		_has_local_pos = true
	_client.send_state(state)

## 透传服务器地址设置（部署后集成方或设置页调用，持久化在客户端侧）。
func set_server_url(url: String) -> void:
	_client.set_server_url(url)

func get_client() -> MultiplayerClient:
	return _client

# ---------- 身份持久化 ----------

func _load_identity() -> void:
	var cfg := ConfigFile.new()
	var nickname := ""
	var uniform := 0
	var sex := 0
	if cfg.load(CONFIG_PATH) == OK:
		nickname = str(cfg.get_value("player", "nickname", "")).strip_edges()
		uniform = clampi(int(cfg.get_value("player", "uniform", 0)), 0, 1)
		sex = clampi(int(cfg.get_value("player", "sex", 0)), 0, 1)
		_show_self_nameplate = bool(cfg.get_value("player", "show_self_nameplate", true))
	if nickname.is_empty():
		nickname = _random_student_name()
	_name_edit.text = nickname
	_uniform_option.selected = uniform
	_sex_option.selected = sex
	if _self_name_check != null:
		_self_name_check.set_pressed_no_signal(_show_self_nameplate)
	_save_identity()

func _save_identity() -> void:
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH) # 保留 [server] 段
	cfg.set_value("player", "nickname", _nickname())
	cfg.set_value("player", "uniform", _uniform_option.selected)
	cfg.set_value("player", "sex", _sex_option.selected)
	cfg.set_value("player", "show_self_nameplate", _show_self_nameplate)
	cfg.save(CONFIG_PATH)

func _nickname() -> String:
	var text := _name_edit.text.strip_edges()
	return text if not text.is_empty() else "学生"

static func _random_student_name() -> String:
	return SURNAMES[randi() % SURNAMES.size()] + GIVEN_NAMES[randi() % GIVEN_NAMES.size()]

# ---------- 按钮动作 ----------

## 进房间前昵称强制校验：不合法禁止并提示、聚焦昵称框，返回 false。
func _check_nickname() -> bool:
	var problem := MultiplayerClient.validate_nickname(_name_edit.text)
	if problem.is_empty():
		return true
	_set_status(problem)
	multiplayer_error.emit(problem)
	_name_edit.grab_focus()
	return false

func _on_create_pressed() -> void:
	ui_clicked.emit()
	if not _check_nickname():
		return
	_save_identity()
	_last_room_code = "" # 新房间码未定，失败重试不误用旧房间
	_set_status("正在创建房间…")
	_client.create_room(_nickname(), _uniform_option.selected, _sex_option.selected)

func _on_join_pressed() -> void:
	ui_clicked.emit()
	if not _check_nickname():
		return
	_save_identity()
	_last_room_code = _code_edit.text.strip_edges().to_upper()
	_set_status("正在加入房间…")
	_client.join_room(_code_edit.text, _nickname(),
		_uniform_option.selected, _sex_option.selected)

func _on_refresh_pressed() -> void:
	ui_clicked.emit()
	_set_status("正在刷新房间列表…")
	_client.fetch_room_list()

func _on_leave_pressed() -> void:
	ui_clicked.emit()
	_last_room_code = ""
	_client.leave_room() # disconnected 回调里统一清理 + 发 room_left

## 「立即重试」：重连中重置退避马上重连；已失败断开（加入被拒等）
## 则按最近房间码重新加入。成功/再次排定重连后按钮状态随信号更新。
func _on_retry_pressed() -> void:
	ui_clicked.emit()
	if _client.can_retry():
		_reconnecting = true
		_reconnect_attempt = 1 # 退避已重置，本次为第 1 次尝试
		_set_status("正在立即重连…")
		_client.retry_now()
	elif not _last_room_code.is_empty():
		if not _check_nickname():
			return
		_reconnecting = true
		_reconnect_attempt = 0
		_set_status("正在重新加入房间 %s…" % _last_room_code)
		_client.join_room(_last_room_code, _nickname(),
			_uniform_option.selected, _sex_option.selected)

## 「取消重连」：用户主动退出持续重试（重连中走 leave_room 统一清理）。
func _on_cancel_retry_pressed() -> void:
	ui_clicked.emit()
	_last_room_code = ""
	_reconnecting = false
	_retry_row.visible = false
	_toast_label.visible = false
	if _client.can_retry() or _in_room:
		_client.leave_room()
	else:
		_set_status("已取消重试")

func _on_copy_pressed() -> void:
	ui_clicked.emit()
	if not _room_code.is_empty():
		DisplayServer.clipboard_set(_room_code)
		_set_status("房间码 %s 已复制，发给同学一起玩" % _room_code)

func _on_close_pressed() -> void:
	ui_clicked.emit()
	hide_panel()

func _on_random_name_pressed() -> void:
	ui_clicked.emit()
	_name_edit.text = _random_student_name()
	_save_identity()

func _on_send_chat_pressed() -> void:
	ui_clicked.emit()
	_send_chat_from(_chat_edit)

func _on_mini_send_pressed() -> void:
	ui_clicked.emit()
	_send_chat_from(_mini_chat_edit)

func _send_chat_from(edit: LineEdit) -> void:
	var text := edit.text.strip_edges()
	if text.is_empty() or not _in_room:
		return
	edit.text = ""
	_client.send_chat(text)
	# 本地先上屏（服务器不回显时也能看到自己的话），回显去重见 _on_client_chat
	_last_own_chat = text
	_last_own_chat_msec = Time.get_ticks_msec()
	_append_chat(_client.get_self_name(), text)

# ---------- 客户端信号处理 ----------

func _on_client_connected(room_code: String, self_id: String, players: Array) -> void:
	var first_entry := not _in_room
	_in_room = true
	_room_code = room_code
	_last_room_code = room_code
	_self_id = self_id
	_reconnecting = false
	_reconnect_attempt = 0
	_retry_row.visible = false
	_toast_label.visible = false
	# 全量重建远程玩家（首连与重连同一路径，重连时旧人影先清掉防重复）
	_clear_remotes()
	for entry: Variant in players:
		if entry is Dictionary:
			var info := entry as Dictionary
			if str(info.get("id", "")) != _self_id:
				_spawn_remote(info)
	_set_status("已进入房间 %s" % room_code if first_entry else "已重新连接房间 %s" % room_code)
	if not first_entry and _has_last_local_state:
		_client.send_state(_last_local_state) # 恢复后立即上报当前位置
	_refresh_view()
	_refresh_player_list()
	if first_entry:
		_append_chat("系统", "已进入房间 %s，把房间码发给同学即可加入" % room_code)
		room_entered.emit(room_code, self_id)

## 服务器最终昵称（重名后缀）：更新输入框/保存/玩家列表/自己名牌。
func _on_self_name_updated(player_name: String) -> void:
	_name_edit.text = player_name
	_save_identity()
	_refresh_player_list()
	_update_self_nameplate()

func _on_client_player_joined(info: Dictionary) -> void:
	if str(info.get("id", "")) == _self_id:
		_on_self_name_updated(str(info.get("name", _nickname())))
	elif str(info.get("id", "")) != _self_id:
		_spawn_remote(info)
		_append_chat("系统", "%s 加入了房间" % str(info.get("name", "玩家")))
	_refresh_player_list()
	player_joined.emit(info)

func _on_client_player_left(id: String) -> void:
	var remote := _remotes.get(id) as RemotePlayer
	if remote != null:
		_append_chat("系统", "%s 离开了房间" % remote.player_name)
		_remove_remote(id)
	_refresh_player_list()
	player_left.emit(id)

func _on_client_state(id: String, state: Dictionary) -> void:
	var remote := _remotes.get(id) as RemotePlayer
	if remote == null:
		# join 包漏了/顺序颠倒时占位生成，名字等 join 到达再刷新
		remote = _spawn_remote({"id": id, "name": "玩家"})
	if remote != null:
		remote.apply_state(state)

func _on_client_chat(id: String, player_name: String, text: String) -> void:
	chat_received.emit(id, player_name, text)
	var remote := _remotes.get(id) as RemotePlayer
	if remote != null:
		if remote.player_name != player_name:
			remote.set_player_name(player_name) # 服务器昵称为准同步名牌
			_refresh_player_list()
		remote.show_chat(text)
	# 自己消息的服务器回显与本地上屏去重（3 秒内同文案视为回显）
	if id == _self_id and text == _last_own_chat \
			and Time.get_ticks_msec() - _last_own_chat_msec < 3000:
		return
	_append_chat(player_name, text)
	if not _root.visible:
		_toast_label.text = "%s：%s" % [player_name, text]
		_toast_label.visible = true
		_toast_left = 4.0

func _on_client_disconnected(reason: String) -> void:
	var was_in_room := _in_room
	_in_room = false
	_room_code = ""
	_self_id = ""
	_reconnecting = false
	_reconnect_attempt = 0
	_clear_remotes()
	if reason == "left":
		_retry_row.visible = false
		_set_status("已离开房间" if was_in_room else "已取消连接")
	elif not _last_room_code.is_empty():
		# 失败断开（加入被拒等）：保留「立即重试」按原房间码重新加入
		_retry_row.visible = true
		_set_status("%s（可点立即重试）" % reason)
	else:
		_retry_row.visible = false
		_set_status(reason)
	_toast_label.visible = false
	_refresh_view()
	if was_in_room:
		room_left.emit()

func _on_client_error(message: String) -> void:
	_set_status(message)
	multiplayer_error.emit(message)

func _on_client_reconnecting(attempt: int, delay_sec: float) -> void:
	_reconnecting = true
	_reconnect_attempt = attempt
	_retry_row.visible = true # 重连中显示「立即重试/取消重连」
	_set_status("连接中断，%.1f 秒后第 %d 次重连…（可点立即重试）" % [delay_sec, attempt])
	reconnecting.emit(attempt, delay_sec) # 供集成方游戏内提示
	_refresh_view()

func _on_room_list_received(rooms: Array) -> void:
	for child in _room_list_box.get_children():
		child.queue_free()
	if rooms.is_empty():
		_room_list_hint.text = "暂无公开房间，创建一个邀请同学吧"
		_room_list_hint.visible = true
		_set_status("房间列表已刷新")
		return
	_room_list_hint.visible = false
	for entry: Variant in rooms:
		var room := entry as Dictionary
		var code := str(room.get("code", room.get("room_code", room.get("id", ""))))
		if code.is_empty():
			continue
		var count := _room_player_count(room)
		var max_players := int(room.get("max_players", room.get("max", 0)))
		var label := "房间 %s · %d 人" % [code, count]
		if max_players > 0:
			label += " / %d" % max_players
		var host := str(room.get("host", room.get("name", "")))
		if not host.is_empty():
			label += " · 房主 %s" % host
		var btn := _make_button(label, false, 22)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.pressed.connect(_on_room_row_pressed.bind(code))
		_room_list_box.add_child(btn)
	_set_status("房间列表已刷新（%d 个）" % rooms.size())

func _room_player_count(room: Dictionary) -> int:
	var players: Variant = room.get("players", 0)
	if players is Array:
		return (players as Array).size()
	return int(players)

func _on_room_row_pressed(code: String) -> void:
	ui_clicked.emit()
	_code_edit.text = code
	_on_join_pressed()

# ---------- 自己名牌 ----------

## 自己头顶名牌显隐/位置维护：仅在房间 + 设置开启 + 未被临时隐藏时显示。
## 有本地玩家节点时挂其子节点（头顶 2.02m）；否则挂远程父节点按上报位置跟随。
func _update_self_nameplate() -> void:
	var should_show := _in_room and _show_self_nameplate \
		and not _self_nameplate_forced_hidden
	if not should_show:
		if _self_label != null and is_instance_valid(_self_label):
			_self_label.visible = false
		return
	if _self_label == null or not is_instance_valid(_self_label):
		_self_label = Label3D.new()
		_self_label.font = WB.system_font()
		_self_label.font_size = 72
		_self_label.pixel_size = 0.0042
		_self_label.modulate = Color(0.65, 0.95, 0.75) # 自己名牌淡绿，与他人白色区分
		_self_label.outline_size = 26
		_self_label.outline_modulate = Color(0.02, 0.05, 0.10, 0.85)
		_self_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_self_label.double_sided = true
		_self_label.no_depth_test = true
		_self_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		if _local_player != null and is_instance_valid(_local_player):
			_local_player.add_child(_self_label)
			_self_label.position = Vector3(0, 2.02, 0)
		else:
			var parent: Node = _remote_parent
			if parent == null and is_inside_tree():
				parent = get_tree().current_scene
			if parent == null:
				_self_label.free()
				_self_label = null
				return
			parent.add_child(_self_label)
	_self_label.text = _client.get_self_name()
	_self_label.visible = true
	if (_local_player == null or not is_instance_valid(_local_player)) and _has_local_pos:
		_self_label.global_position = _last_local_pos + Vector3(0, 2.02, 0)

# ---------- 远程玩家管理 ----------

func _spawn_remote(info: Dictionary) -> RemotePlayer:
	var id := str(info.get("id", ""))
	if id.is_empty():
		return null
	var existing := _remotes.get(id) as RemotePlayer
	if existing != null and is_instance_valid(existing):
		existing.setup(info) # 刷新名字/外观（占位玩家补全信息）
		return existing
	var parent: Node = _remote_parent
	if parent == null:
		parent = get_tree().current_scene
	if parent == null:
		return null
	var remote := RemotePlayer.new()
	remote.name = "RemotePlayer_" + id
	parent.add_child(remote)
	remote.setup(info)
	_remotes[id] = remote
	return remote

func _remove_remote(id: String) -> void:
	var remote := _remotes.get(id) as RemotePlayer
	_remotes.erase(id)
	if remote != null and is_instance_valid(remote):
		remote.queue_free()

func _clear_remotes() -> void:
	for id: String in _remotes.keys():
		_remove_remote(id)
	_remotes.clear()

# ---------- 视图刷新 ----------

func _refresh_view() -> void:
	_lobby_box.visible = not _in_room
	_room_box.visible = _in_room
	_mini_bar.visible = _in_room and not _root.visible
	if _reconnecting and not _root.visible:
		_toast_label.text = "连接中断，正在重连（第 %d 次）…" % maxi(_reconnect_attempt, 1)
		_toast_label.visible = true # 面板收起时游戏内常驻重连提示
	else:
		_toast_label.visible = _toast_label.visible and _in_room and not _root.visible \
			and not _reconnecting
	if _in_room:
		_room_title_label.text = "房间 %s" % _room_code
		_mini_room_button.text = "房间 %s · %d人" % [_room_code, _remotes.size() + 1]

func _refresh_player_list() -> void:
	if not _in_room:
		return
	var names: Array[String] = ["%s（我）" % _client.get_self_name()]
	for id: String in _remotes:
		var remote := _remotes[id] as RemotePlayer
		if is_instance_valid(remote):
			names.append(remote.player_name)
	_player_list_label.text = "玩家（%d）：%s" % [names.size(), "、".join(names)]
	_mini_room_button.text = "房间 %s · %d人" % [_room_code, names.size()]

func _set_status(text: String) -> void:
	_status_label.text = text

func _append_chat(player_name: String, text: String) -> void:
	_chat_log.append_text("%s：%s\n" % [player_name, text])

# ---------- 界面构建（风格同 main_menu：深色半透明面板 + 圆角按钮） ----------

func _build() -> void:
	_root = Control.new()
	_root.name = "MultiplayerRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.visible = false
	add_child(_root)
	var mask := ColorRect.new()
	mask.color = Color(0.02, 0.05, 0.10, 0.55)
	mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(mask)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)
	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(780, 620)
	_panel.add_theme_stylebox_override("panel", _panel_style())
	center.add_child(_panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	_panel.add_child(vbox)
	var title := _make_label("联机大厅", 36, Color.WHITE)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)
	_lobby_box = _build_lobby()
	vbox.add_child(_lobby_box)
	_room_box = _build_room()
	vbox.add_child(_room_box)
	_status_label = _make_label("", 20, Color(0.65, 0.82, 1.0))
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_status_label)
	# 重连中/失败时才显示：立即重试（重置退避）+ 取消重连（主动退出）
	_retry_row = HBoxContainer.new()
	_retry_row.add_theme_constant_override("separation", 10)
	_retry_row.visible = false
	_retry_button = _make_button("立即重试", true, 24)
	_retry_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_retry_button.pressed.connect(_on_retry_pressed)
	_retry_row.add_child(_retry_button)
	var cancel_retry_btn := _make_button("取消重连", false, 24)
	cancel_retry_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel_retry_btn.pressed.connect(_on_cancel_retry_pressed)
	_retry_row.add_child(cancel_retry_btn)
	vbox.add_child(_retry_row)
	_build_mini_bar()

func _build_lobby() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# 昵称行
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 10)
	name_row.add_child(_make_label("昵称", 24, Color.WHITE))
	_name_edit = _make_line_edit("设置昵称（2-12字，进房间必填）",
		MultiplayerClient.NICKNAME_MAX_LENGTH)
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(func(_t: String) -> void: _save_identity())
	name_row.add_child(_name_edit)
	var dice := _make_button("随机", false, 22)
	dice.pressed.connect(_on_random_name_pressed)
	name_row.add_child(dice)
	box.add_child(name_row)
	# 校服/性别行（决定远程玩家看到的外观）
	var look_row := HBoxContainer.new()
	look_row.add_theme_constant_override("separation", 10)
	look_row.add_child(_make_label("校服", 24, Color.WHITE))
	_uniform_option = _make_option(["红白校服", "蓝黑校服"])
	_uniform_option.item_selected.connect(func(_i: int) -> void: _save_identity())
	look_row.add_child(_uniform_option)
	look_row.add_child(_make_label("性别", 24, Color.WHITE))
	_sex_option = _make_option(["男", "女"])
	_sex_option.item_selected.connect(func(_i: int) -> void: _save_identity())
	look_row.add_child(_sex_option)
	box.add_child(look_row)
	_self_name_check = CheckBox.new()
	_self_name_check.text = "显示自己头顶名字（第三人称）"
	_self_name_check.focus_mode = Control.FOCUS_NONE
	_self_name_check.add_theme_font_override("font", WB.system_font())
	_self_name_check.add_theme_font_size_override("font_size", 22)
	_self_name_check.add_theme_color_override("font_color", Color.WHITE)
	_self_name_check.add_theme_color_override("font_hover_color", Color.WHITE)
	_self_name_check.add_theme_color_override("font_pressed_color", Color.WHITE)
	_self_name_check.add_theme_color_override("font_focus_color", Color.WHITE)
	_self_name_check.toggled.connect(func(on: bool) -> void:
		ui_clicked.emit()
		_show_self_nameplate = on
		_save_identity()
		_update_self_nameplate())
	box.add_child(_self_name_check)
	var create_btn := _make_button("创建房间", true, 28)
	create_btn.custom_minimum_size = Vector2(0, 68)
	create_btn.pressed.connect(_on_create_pressed)
	box.add_child(create_btn)
	# 房间码加入行
	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 10)
	_code_edit = _make_line_edit("输入房间码", 12)
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.text_submitted.connect(func(_t: String) -> void: _on_join_pressed())
	join_row.add_child(_code_edit)
	var join_btn := _make_button("加入房间", false, 24)
	join_btn.pressed.connect(_on_join_pressed)
	join_row.add_child(join_btn)
	box.add_child(join_row)
	# 公开房间列表
	var list_head := HBoxContainer.new()
	list_head.add_theme_constant_override("separation", 10)
	var list_title := _make_label("公开房间", 24, Color.WHITE)
	list_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_head.add_child(list_title)
	var refresh_btn := _make_button("刷新", false, 22)
	refresh_btn.pressed.connect(_on_refresh_pressed)
	list_head.add_child(refresh_btn)
	box.add_child(list_head)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.get_v_scroll_bar().custom_minimum_size = Vector2(14, 0)
	box.add_child(scroll)
	var list_vbox := VBoxContainer.new()
	list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(list_vbox)
	_room_list_hint = _make_label("点「刷新」查看公开房间", 20, Color(1, 1, 1, 0.65))
	list_vbox.add_child(_room_list_hint)
	_room_list_box = VBoxContainer.new()
	_room_list_box.add_theme_constant_override("separation", 8)
	list_vbox.add_child(_room_list_box)
	var close_btn := _make_button("关闭", false, 24)
	close_btn.pressed.connect(_on_close_pressed)
	box.add_child(close_btn)
	return box

func _build_room() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	_room_title_label = _make_label("房间", 30, Color.WHITE)
	_room_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_room_title_label)
	var copy_btn := _make_button("复制房间码", false, 22)
	copy_btn.pressed.connect(_on_copy_pressed)
	head.add_child(copy_btn)
	box.add_child(head)
	_player_list_label = _make_label("", 21, Color(1, 1, 1, 0.9))
	_player_list_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_player_list_label)
	_chat_log = RichTextLabel.new()
	_chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_chat_log.scroll_following = true
	_chat_log.bbcode_enabled = false
	_chat_log.add_theme_font_override("normal_font", WB.system_font())
	_chat_log.add_theme_font_size_override("normal_font_size", 21)
	_chat_log.add_theme_color_override("default_color", Color(1, 1, 1, 0.92))
	var log_style := StyleBoxFlat.new()
	log_style.bg_color = Color(0.0, 0.0, 0.0, 0.35)
	log_style.set_corner_radius_all(14)
	log_style.set_content_margin_all(14)
	_chat_log.add_theme_stylebox_override("normal", log_style)
	box.add_child(_chat_log)
	var chat_row := HBoxContainer.new()
	chat_row.add_theme_constant_override("separation", 10)
	_chat_edit = _make_line_edit("说点什么…", MultiplayerClient.MAX_CHAT_LENGTH)
	_chat_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_edit.text_submitted.connect(func(_t: String) -> void: _on_send_chat_pressed())
	chat_row.add_child(_chat_edit)
	var send_btn := _make_button("发送", true, 24)
	send_btn.pressed.connect(_on_send_chat_pressed)
	chat_row.add_child(send_btn)
	box.add_child(chat_row)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	var leave_btn := _make_button("退出房间", false, 24)
	leave_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	leave_btn.pressed.connect(_on_leave_pressed)
	foot.add_child(leave_btn)
	var close_btn := _make_button("关闭面板", false, 24)
	close_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn.pressed.connect(_on_close_pressed)
	foot.add_child(close_btn)
	box.add_child(foot)
	return box

## 游戏内小条：左上角房间按钮 + 底部聊天条 + 聊天浮字（面板收起且在房间时显示）。
func _build_mini_bar() -> void:
	_mini_bar = HBoxContainer.new()
	_mini_bar.add_theme_constant_override("separation", 10)
	_mini_bar.anchor_left = 0.0
	_mini_bar.anchor_right = 1.0
	_mini_bar.anchor_top = 1.0
	_mini_bar.anchor_bottom = 1.0
	_mini_bar.offset_left = 16
	_mini_bar.offset_right = -16
	_mini_bar.offset_top = -76
	_mini_bar.offset_bottom = -16
	_mini_bar.visible = false
	add_child(_mini_bar)
	_mini_room_button = _make_button("房间", false, 22)
	_mini_room_button.pressed.connect(func() -> void:
		ui_clicked.emit()
		show_panel())
	_mini_bar.add_child(_mini_room_button)
	_mini_chat_edit = _make_line_edit("聊天…", MultiplayerClient.MAX_CHAT_LENGTH)
	_mini_chat_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mini_chat_edit.text_submitted.connect(func(_t: String) -> void: _on_mini_send_pressed())
	_mini_bar.add_child(_mini_chat_edit)
	var send_btn := _make_button("发送", true, 22)
	send_btn.pressed.connect(_on_mini_send_pressed)
	_mini_bar.add_child(send_btn)
	_toast_label = _make_label("", 22, Color.WHITE)
	_toast_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_toast_label.add_theme_constant_override("outline_size", 8)
	_toast_label.anchor_left = 0.0
	_toast_label.anchor_right = 1.0
	_toast_label.anchor_top = 1.0
	_toast_label.anchor_bottom = 1.0
	_toast_label.offset_left = 20
	_toast_label.offset_right = -20
	_toast_label.offset_top = -124
	_toast_label.offset_bottom = -84
	_toast_label.visible = false
	add_child(_toast_label)

func _apply_layout() -> void:
	if not is_inside_tree() or _panel == null:
		return
	var view_size := get_viewport().get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return
	_panel.custom_minimum_size = Vector2(
		clampf(view_size.x - 48.0, 340.0, 800.0),
		clampf(view_size.y - 40.0, 420.0, 640.0))

# ---------- 控件工厂（配色/圆角同 main_menu） ----------

func _panel_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.04, 0.06, 0.10, 0.94)
	s.set_corner_radius_all(24)
	s.border_color = Color(1, 1, 1, 0.25)
	s.set_border_width_all(2)
	s.content_margin_left = 28
	s.content_margin_right = 28
	s.content_margin_top = 22
	s.content_margin_bottom = 22
	s.shadow_color = Color(0, 0, 0, 0.5)
	s.shadow_size = 12
	s.shadow_offset = Vector2(0, 4)
	return s

func _make_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", WB.system_font())
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func _make_button(text: String, primary: bool, font_size: int) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 56)
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_focus_color", Color.WHITE)
	btn.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.5))
	if primary:
		btn.add_theme_stylebox_override("normal", _button_style(Color(0.13, 0.38, 0.72, 0.92)))
		btn.add_theme_stylebox_override("hover", _button_style(Color(0.18, 0.46, 0.84, 0.95)))
		btn.add_theme_stylebox_override("pressed", _button_style(Color(0.10, 0.30, 0.60, 0.98)))
	else:
		btn.add_theme_stylebox_override("normal", _button_style(Color(0.05, 0.08, 0.12, 0.72)))
		btn.add_theme_stylebox_override("hover", _button_style(Color(0.10, 0.16, 0.24, 0.82)))
		btn.add_theme_stylebox_override("pressed", _button_style(Color(0.16, 0.42, 0.78, 0.95)))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return btn

func _button_style(bg: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(20)
	s.border_color = Color(1, 1, 1, 0.35)
	s.set_border_width_all(2)
	s.shadow_color = Color(0, 0, 0, 0.35)
	s.shadow_size = 8
	s.shadow_offset = Vector2(0, 3)
	return s

func _make_line_edit(placeholder: String, max_length: int) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.max_length = max_length
	edit.custom_minimum_size = Vector2(0, 56)
	edit.add_theme_font_override("font", WB.system_font())
	edit.add_theme_font_size_override("font_size", 24)
	edit.add_theme_color_override("font_color", Color.WHITE)
	edit.add_theme_color_override("font_placeholder_color", Color(1, 1, 1, 0.45))
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 0.40)
	style.set_corner_radius_all(16)
	style.border_color = Color(1, 1, 1, 0.30)
	style.set_border_width_all(2)
	style.content_margin_left = 16
	style.content_margin_right = 16
	edit.add_theme_stylebox_override("normal", style)
	var focus_style := style.duplicate() as StyleBoxFlat
	focus_style.border_color = Color(0.35, 0.62, 1.0, 0.95)
	edit.add_theme_stylebox_override("focus", focus_style)
	return edit

func _make_option(items: Array[String]) -> OptionButton:
	var option := OptionButton.new()
	option.focus_mode = Control.FOCUS_NONE
	option.custom_minimum_size = Vector2(170, 56)
	for item: String in items:
		option.add_item(item)
	option.add_theme_font_override("font", WB.system_font())
	option.add_theme_font_size_override("font_size", 24)
	option.add_theme_color_override("font_color", Color.WHITE)
	option.add_theme_color_override("font_hover_color", Color.WHITE)
	option.add_theme_color_override("font_pressed_color", Color.WHITE)
	option.add_theme_color_override("font_focus_color", Color.WHITE)
	option.add_theme_stylebox_override("normal", _button_style(Color(0.05, 0.08, 0.12, 0.72)))
	option.add_theme_stylebox_override("hover", _button_style(Color(0.10, 0.16, 0.24, 0.82)))
	option.add_theme_stylebox_override("pressed", _button_style(Color(0.16, 0.42, 0.78, 0.95)))
	option.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return option
