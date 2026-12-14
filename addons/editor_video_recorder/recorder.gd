@tool
extends Node
## シーン表示を一時PNG連番へ取り込み、停止時にFFmpegでGIFまたはMP4へ変換する。

const STORAGE_SETTING := "custom_godot_editor/editor_video_recorder/storage_path"
const FFMPEG_SETTING := "custom_godot_editor/editor_video_recorder/ffmpeg_path"
const FPS_SETTING := "custom_godot_editor/editor_video_recorder/fps"
const WIDTH_SETTING := "custom_godot_editor/editor_video_recorder/output_width"
const HEIGHT_SETTING := "custom_godot_editor/editor_video_recorder/output_height"
const FORMAT_SETTING := "custom_godot_editor/editor_video_recorder/output_format"
const DEFAULT_STORAGE_PATH := "res://recordings"
const FPS_OPTIONS := [24, 30, 60]
const PREVIEW_STEP_REPEAT_DELAY := 0.35
const PREVIEW_STEP_REPEAT_INTERVAL := 0.06
const RECORDING_BLINK_INTERVAL := 0.4
const FILESYSTEM_ACTIVATION_DEBOUNCE_MSEC := 1500
const START_ICON := preload("res://addons/editor_video_recorder/icons/start-ring.svg")
const STOP_ICON := preload("res://addons/editor_video_recorder/icons/stop-ring.svg")

var plugin_ref: EditorPlugin
var record_button: Button
var stop_button: Button
var settings_window: AcceptDialog
var storage_path_edit: LineEdit
var ffmpeg_path_edit: LineEdit
var fps_option: OptionButton
var width_spin: SpinBox
var height_spin: SpinBox
var format_option: OptionButton
var recording := false
var recording_elapsed := 0.0
var recording_blink_elapsed := 0.0
var recording_blink_on := true
var frame_index := 0
var capture_dir := ""
var output_path := ""
var capture_size := Vector2i.ZERO
var encoding_thread: Thread
var encoding := false
var encoding_format := ""
var preview_window: Window
var preview_texture: TextureRect
var preview_slider: HSlider
var preview_label: Label
var preview_timer: Timer
var preview_step_timer: Timer
var preview_dir := ""
var preview_frame_count := 0
var preview_frame_index := 0
var preview_fps := 24
var preview_delete_frames_on_close := true
var preview_loop_enabled := false
var preview_playing := false
var preview_step_direction := 0
var filesystem_activation_signals: Array[Signal] = []
var filesystem_activation_pending := false
var filesystem_activation_fallback := ""
var last_activated_recording_path := ""
var last_recording_activation_msec := -FILESYSTEM_ACTIVATION_DEBOUNCE_MSEC


func _ready() -> void:
	# Nodeは既定でprocess有効。初期化途中にFileSystem scanがエディタを再入させても、
	# ボタン生成前の_processが走らないよう最初に止める。
	set_process(false)
	_ensure_settings()
	_build_toolbar_buttons()
	_build_settings_window()
	_connect_filesystem_activation()


func _exit_tree() -> void:
	set_process(false)
	if recording:
		_finish_recording(false)
	if encoding and encoding_thread != null:
		encoding_thread.wait_to_finish()
	_disconnect_filesystem_activation()
	if is_instance_valid(preview_window):
		preview_window.queue_free()
	if is_instance_valid(settings_window):
		settings_window.queue_free()
	if is_instance_valid(record_button):
		record_button.queue_free()
	if is_instance_valid(stop_button):
		stop_button.queue_free()


func _process(delta: float) -> void:
	if encoding:
		if not encoding_thread.is_alive():
			var result: Dictionary = encoding_thread.wait_to_finish()
			if str(result.get("kind", "encode")) == "media_preview":
				_complete_media_preview_extraction(result)
			else:
				_complete_background_encoding(result)
		return
	if not recording:
		set_process(false)
		return
	recording_elapsed += delta
	_update_recording_indicator(delta)
	var target_frame_count := int(floor(recording_elapsed * float(_get_fps())))
	if target_frame_count <= frame_index:
		return
	var image := _capture_scene_image()
	if image == null or image.is_empty():
		_stop_with_error("録画対象が見つからなくなったため停止しました。")
		return
	image = _prepare_output_image(image)
	var source_path := capture_dir.path_join("frame_%08d.png" % frame_index)
	var error := image.save_png(source_path)
	if error != OK:
		_stop_with_error("フレームを書き込めません: %s" % error_string(error))
		return
	frame_index += 1
	# PNG保存が指定FPSに追いつかなかった区間は同じ画像で補完する。
	# これによりFFmpegへ渡すフレーム数が実時間と一致し、高FPSでも早送りにならない。
	while frame_index < target_frame_count:
		var duplicate_path := capture_dir.path_join("frame_%08d.png" % frame_index)
		error = DirAccess.copy_absolute(source_path, duplicate_path)
		if error != OK:
			_stop_with_error("補完フレームを書き込めません: %s" % error_string(error))
			return
		frame_index += 1
	if is_instance_valid(stop_button):
		stop_button.tooltip_text = "録画を停止して保存（%dフレーム）" % frame_index


func _prepare_output_image(image: Image) -> Image:
	if image.get_size() != capture_size:
		image.resize(capture_size.x, capture_size.y, Image.INTERPOLATE_LANCZOS)
	var output_width := _get_output_width()
	var output_height := _get_output_height()
	if output_width <= 0 or output_height <= 0 or image.get_size() == Vector2i(output_width, output_height):
		return image
	var scale_ratio := minf(
		float(output_width) / float(image.get_width()),
		float(output_height) / float(image.get_height())
	)
	var fitted_size := Vector2i(
		maxi(1, int(round(image.get_width() * scale_ratio))),
		maxi(1, int(round(image.get_height() * scale_ratio)))
	)
	image.resize(fitted_size.x, fitted_size.y, Image.INTERPOLATE_LANCZOS)
	var canvas := Image.create(output_width, output_height, false, Image.FORMAT_RGBA8)
	canvas.fill(Color.BLACK)
	var offset := Vector2i((output_width - fitted_size.x) / 2, (output_height - fitted_size.y) / 2)
	canvas.blit_rect(image, Rect2i(Vector2i.ZERO, fitted_size), offset)
	return canvas


func _build_toolbar_buttons() -> void:
	record_button = Button.new()
	record_button.name = "EditorVideoRecordToolbarButton"
	record_button.flat = true
	record_button.focus_mode = Control.FOCUS_NONE
	record_button.tooltip_text = "動画の録画を開始"
	stop_button = Button.new()
	stop_button.name = "EditorVideoStopToolbarButton"
	stop_button.flat = true
	stop_button.focus_mode = Control.FOCUS_NONE
	stop_button.tooltip_text = "録画停止（録画中のみ使用可能）"
	stop_button.disabled = true
	record_button.icon = START_ICON
	stop_button.icon = STOP_ICON
	record_button.pressed.connect(_start_recording)
	stop_button.pressed.connect(_finish_recording.bind(true))
	if plugin_ref.has_method("add_feature_settings_context_menu"):
		plugin_ref.call("add_feature_settings_context_menu", record_button, "editor_video_recorder")
	plugin_ref.add_control_to_container(EditorPlugin.CONTAINER_TOOLBAR, record_button)
	plugin_ref.add_control_to_container(EditorPlugin.CONTAINER_TOOLBAR, stop_button)
	call_deferred("_place_toolbar_buttons")


func _place_toolbar_buttons() -> void:
	if not is_instance_valid(record_button) or not is_instance_valid(stop_button):
		return
	var editor_base := plugin_ref.get_editor_interface().get_base_control()
	var screenshot_button := editor_base.find_child("EditorScreenshotToolbarButton", true, false) as Button
	if screenshot_button == null or screenshot_button.get_parent() == null:
		return
	var toolbar := screenshot_button.get_parent()
	if record_button.get_parent() != toolbar:
		record_button.reparent(toolbar)
	if stop_button.get_parent() != toolbar:
		stop_button.reparent(toolbar)
	var insert_index := screenshot_button.get_index() + 1
	toolbar.move_child(record_button, insert_index)
	toolbar.move_child(stop_button, insert_index + 1)


func _start_recording() -> void:
	var first_image := _capture_scene_image()
	if first_image == null or first_image.is_empty():
		_show_result("録画対象がありません。実行中は埋め込みゲームを使用してください。", true)
		return
	capture_size = first_image.get_size()
	var settings := EditorInterface.get_editor_settings()
	var storage := _get_absolute_storage_path()
	if DirAccess.make_dir_recursive_absolute(storage) != OK:
		_show_result("保存先を作成できません: %s" % storage, true)
		return
	var stamp := Time.get_datetime_string_from_system(false, true).replace("-", "").replace(":", "").replace(" ", "_")
	var output_format := _get_output_format()
	output_path = storage.path_join("%s_%s.%s" % [stamp, _get_scene_name(), output_format])
	if DirAccess.make_dir_recursive_absolute(output_path.get_base_dir()) != OK:
		_show_result("出力先フォルダーを作成できません: %s" % output_path.get_base_dir(), true)
		return
	capture_dir = OS.get_user_data_dir().path_join("editor_video_frames_%d" % Time.get_ticks_msec())
	if DirAccess.make_dir_recursive_absolute(capture_dir) != OK:
		_show_result("一時フォルダーを作成できません。", true)
		return
	recording = true
	frame_index = 0
	recording_elapsed = 0.0
	recording_blink_elapsed = 0.0
	recording_blink_on = true
	_update_record_button_alpha(1.0)
	record_button.disabled = true
	stop_button.disabled = false
	set_process(true)
	_show_result("録画を開始しました。停止ボタンで%sへ保存します。" % _get_output_format().to_upper(), false)


func _finish_recording(encode: bool) -> void:
	recording = false
	_reset_recording_indicator()
	if is_instance_valid(record_button):
		record_button.disabled = encode
	if is_instance_valid(stop_button):
		stop_button.disabled = true
		stop_button.tooltip_text = "録画停止（録画中のみ使用可能）"
	if not encode or frame_index == 0:
		set_process(false)
		_cleanup_frames()
		return
	var ffmpeg := str(EditorInterface.get_editor_settings().get_setting(FFMPEG_SETTING)).strip_edges()
	if ffmpeg.is_empty():
		ffmpeg = "ffmpeg"
	var native_width := capture_size.x & ~1
	var native_height := capture_size.y & ~1
	var video_filter := "scale=%d:%d" % [native_width, native_height]
	var output_width := _get_output_width()
	var output_height := _get_output_height()
	if output_width > 0 and output_height > 0:
		video_filter = "scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2" % [
			output_width, output_height, output_width, output_height,
		]
	encoding_format = _get_output_format()
	var job := {
		"ffmpeg": ffmpeg,
		"format": encoding_format,
		"fps": _get_fps(),
		"capture_dir": capture_dir,
		"output_path": output_path,
		"video_filter": video_filter,
	}
	encoding = true
	encoding_thread = Thread.new()
	var thread_error := encoding_thread.start(_run_encode_job.bind(job))
	if thread_error != OK:
		encoding = false
		record_button.disabled = false
		set_process(false)
		_show_result("バックグラウンド変換を開始できません: %s" % error_string(thread_error), true)
		return
	set_process(true)
	_show_result("%sをバックグラウンドで作成しています。" % encoding_format.to_upper(), false)


func _run_encode_job(job: Dictionary) -> Dictionary:
	var command_output: Array = []
	var exit_code := _encode_gif_job(job, command_output) \
		if job.format == "gif" else _encode_mp4_job(job, command_output)
	return {"kind": "encode", "exit_code": exit_code, "output": command_output, "job": job}


func _encode_mp4_job(job: Dictionary, command_output: Array) -> int:
	var args := PackedStringArray([
		"-y", "-reinit_filter", "0", "-framerate", str(job.fps), "-i", str(job.capture_dir).path_join("frame_%08d.png"),
		"-vf", str(job.video_filter), "-c:v", "libx264", "-preset", "medium", "-crf", "16",
		"-pix_fmt", "yuv420p", str(job.output_path),
	])
	return OS.execute(str(job.ffmpeg), args, command_output, true, false)


func _encode_gif_job(job: Dictionary, command_output: Array) -> int:
	var palette_path := str(job.capture_dir).path_join("palette.png")
	var input_pattern := str(job.capture_dir).path_join("frame_%08d.png")
	var palette_args := PackedStringArray([
		"-y", "-reinit_filter", "0", "-framerate", str(job.fps), "-i", input_pattern,
		"-vf", str(job.video_filter) + ",palettegen=stats_mode=diff", "-frames:v", "1", "-update", "1", palette_path,
	])
	var exit_code := OS.execute(str(job.ffmpeg), palette_args, command_output, true, false)
	if exit_code != 0:
		return exit_code
	var gif_filter := "[0:v]%s[scaled];[scaled][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle" % str(job.video_filter)
	var gif_args := PackedStringArray([
		"-y", "-reinit_filter", "0", "-framerate", str(job.fps), "-i", input_pattern, "-i", palette_path,
		"-lavfi", gif_filter, "-loop", "0", str(job.output_path),
	])
	return OS.execute(str(job.ffmpeg), gif_args, command_output, true, false)


func _get_ffmpeg_error(command_output: Array) -> String:
	var text := "\n".join(PackedStringArray(command_output)).strip_edges()
	if text.is_empty():
		return "実行ファイルを起動できません（FFmpegパスを確認してください）"
	var lines := text.split("\n", false)
	return " / ".join(lines.slice(maxi(0, lines.size() - 3))).strip_edges()


func _complete_background_encoding(result: Dictionary) -> void:
	encoding = false
	encoding_thread = null
	set_process(false)
	record_button.disabled = false
	var job: Dictionary = result.job
	if int(result.exit_code) != 0:
		_show_result("FFmpegで%s化できませんでした: %s\n連番画像: %s" % [
			str(job.format).to_upper(), _get_ffmpeg_error(result.output), str(job.capture_dir),
		], true)
		capture_dir = ""
		return
	_show_result("保存しました: %s（フレームプレビューを開きます）" % str(job.output_path), false)
	if ProjectSettings.localize_path(str(job.output_path)).begins_with("res://"):
		plugin_ref.get_editor_interface().get_resource_filesystem().scan()
	_open_frame_preview(str(job.capture_dir), frame_index, int(job.fps), str(job.output_path))
	capture_dir = ""


func _connect_filesystem_activation() -> void:
	var dock := plugin_ref.get_editor_interface().get_file_system_dock()
	if dock == null:
		return
	for tree: Tree in dock.find_children("*", "Tree", true, false):
		var callback := Callable(self, "_on_filesystem_tree_activated").bind(tree)
		if not tree.item_activated.is_connected(callback):
			tree.item_activated.connect(callback)
			filesystem_activation_signals.append(tree.item_activated)
	for item_list: ItemList in dock.find_children("*", "ItemList", true, false):
		var callback := Callable(self, "_on_filesystem_item_list_activated").bind(item_list)
		if not item_list.item_activated.is_connected(callback):
			item_list.item_activated.connect(callback)
			filesystem_activation_signals.append(item_list.item_activated)


func _disconnect_filesystem_activation() -> void:
	for activation_signal: Signal in filesystem_activation_signals:
		for connection: Dictionary in activation_signal.get_connections():
			if connection.callable.get_object() == self:
				activation_signal.disconnect(connection.callable)
	filesystem_activation_signals.clear()


func _on_filesystem_tree_activated(tree: Tree) -> void:
	var item := tree.get_selected()
	if item != null:
		_queue_recording_activation(_metadata_as_path(item.get_metadata(0)))


func _on_filesystem_item_list_activated(index: int, item_list: ItemList) -> void:
	_queue_recording_activation(_metadata_as_path(item_list.get_item_metadata(index)))


func _queue_recording_activation(fallback_path: String) -> void:
	if _is_recording_resource_path(fallback_path):
		filesystem_activation_fallback = fallback_path
	if filesystem_activation_pending:
		return
	filesystem_activation_pending = true
	# FileSystemの選択パスはitem_activated発火時点では更新途中の場合がある。
	# 次のアイドルフレームでEditorInterfaceから確定済みの選択を取得する。
	call_deferred("_open_activated_recording")


func _open_activated_recording() -> void:
	filesystem_activation_pending = false
	var path := filesystem_activation_fallback
	filesystem_activation_fallback = ""
	if not _is_recording_resource_path(path):
		for selected_path: String in plugin_ref.get_editor_interface().get_selected_paths():
			if _is_recording_resource_path(selected_path):
				path = selected_path
				break
	if _is_recording_resource_path(path):
		var now := Time.get_ticks_msec()
		if path == last_activated_recording_path \
				and now - last_recording_activation_msec < FILESYSTEM_ACTIVATION_DEBOUNCE_MSEC:
			return
		last_activated_recording_path = path
		last_recording_activation_msec = now
		_try_open_recording_path(path)


func _metadata_as_path(value: Variant) -> String:
	if value is String:
		return value
	if value is StringName or value is NodePath:
		return String(value)
	return ""


func _is_recording_resource_path(path: String) -> bool:
	return path.begins_with("res://") and path.get_extension().to_lower() in ["gif", "mp4"]


func _try_open_recording_path(path: String) -> void:
	if not _is_recording_resource_path(path):
		return
	if encoding:
		# FileSystemは1回のダブルクリックで複数の内部item_activatedを
		# 発火する場合がある。すでに変換・展開中なら重複要求として無視する。
		return
	var ffmpeg := str(EditorInterface.get_editor_settings().get_setting(FFMPEG_SETTING)).strip_edges()
	if ffmpeg.is_empty():
		ffmpeg = "ffmpeg"
	var directory := OS.get_user_data_dir().path_join("editor_recording_preview_%d" % Time.get_ticks_msec())
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		_show_result("録画プレビュー用フォルダーを作成できません。", true)
		return
	var job := {
		"ffmpeg": ffmpeg,
		"source_path": ProjectSettings.globalize_path(path),
		"resource_path": path,
		"preview_dir": directory,
		"fps": _get_fps(),
	}
	encoding = true
	record_button.disabled = true
	encoding_thread = Thread.new()
	var thread_error := encoding_thread.start(_run_media_preview_extract_job.bind(job))
	if thread_error != OK:
		encoding = false
		record_button.disabled = false
		_cleanup_frame_dir(directory)
		_show_result("録画プレビューを開始できません: %s" % error_string(thread_error), true)
		return
	set_process(true)


func _run_media_preview_extract_job(job: Dictionary) -> Dictionary:
	var command_output: Array = []
	var args := PackedStringArray([
		"-y", "-i", str(job.source_path), "-vsync", "0", "-start_number", "0",
		str(job.preview_dir).path_join("frame_%08d.png"),
	])
	var exit_code := OS.execute(str(job.ffmpeg), args, command_output, true, false)
	return {"kind": "media_preview", "exit_code": exit_code, "output": command_output, "job": job}


func _complete_media_preview_extraction(result: Dictionary) -> void:
	encoding = false
	encoding_thread = null
	set_process(false)
	record_button.disabled = false
	var job: Dictionary = result.job
	var directory := str(job.preview_dir)
	if int(result.exit_code) != 0:
		_show_result("録画ファイルを展開できませんでした: %s" % _get_ffmpeg_error(result.output), true)
		_cleanup_frame_dir(directory)
		return
	var frame_directory := DirAccess.open(directory)
	var count := 0
	if frame_directory != null:
		for file_name: String in frame_directory.get_files():
			if file_name.begins_with("frame_") and file_name.ends_with(".png"):
				count += 1
	if count == 0:
		_show_result("録画ファイルに表示可能なフレームがありません。", true)
		_cleanup_frame_dir(directory)
		return
	_open_frame_preview(directory, count, int(job.fps), str(job.resource_path))


func _open_frame_preview(
	directory: String,
	count: int,
	fps: int,
	saved_path: String,
	delete_frames_on_close: bool = true
) -> void:
	if is_instance_valid(preview_window):
		_close_frame_preview()
	preview_dir = directory
	preview_frame_count = count
	preview_frame_index = 0
	preview_fps = fps
	preview_playing = false
	preview_delete_frames_on_close = delete_frames_on_close
	preview_window = Window.new()
	preview_window.title = "録画フレーム確認 — %s" % saved_path.get_file()
	preview_window.min_size = Vector2i(720, 520)
	preview_window.size = Vector2i(960, 700)
	preview_window.close_requested.connect(_close_frame_preview)
	plugin_ref.get_editor_interface().get_base_control().add_child(preview_window)

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 10)
	root.add_theme_constant_override("separation", 8)
	preview_window.add_child(root)
	preview_texture = TextureRect.new()
	preview_texture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(preview_texture)
	preview_slider = HSlider.new()
	preview_slider.max_value = maxi(0, count - 1)
	preview_slider.step = 1
	preview_slider.value_changed.connect(_on_preview_slider_changed)
	var timeline_margin := MarginContainer.new()
	timeline_margin.add_theme_constant_override("margin_left", 56)
	timeline_margin.add_theme_constant_override("margin_right", 56)
	timeline_margin.add_child(preview_slider)
	root.add_child(timeline_margin)

	var controls := HBoxContainer.new()
	controls.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(controls)
	var first_button := Button.new()
	first_button.text = "|◀"
	first_button.tooltip_text = "先頭フレーム"
	first_button.pressed.connect(_jump_preview.bind(0))
	controls.add_child(first_button)
	var previous_button := Button.new()
	previous_button.text = "◀ 1フレーム"
	previous_button.button_down.connect(_start_preview_step_hold.bind(-1))
	previous_button.button_up.connect(_stop_preview_step_hold)
	controls.add_child(previous_button)
	var play_button := Button.new()
	play_button.text = "再生 / 一時停止"
	# 重いフレーム読込中でも、一時停止をクリックした時点で反映する。
	play_button.button_down.connect(_toggle_preview_playback)
	controls.add_child(play_button)
	var loop_button := CheckButton.new()
	loop_button.text = "ループ"
	loop_button.tooltip_text = "最終フレームの次に先頭へ戻って再生"
	loop_button.button_pressed = preview_loop_enabled
	loop_button.toggled.connect(_on_preview_loop_toggled)
	controls.add_child(loop_button)
	var next_button := Button.new()
	next_button.text = "1フレーム ▶"
	next_button.button_down.connect(_start_preview_step_hold.bind(1))
	next_button.button_up.connect(_stop_preview_step_hold)
	controls.add_child(next_button)
	var last_button := Button.new()
	last_button.text = "▶|"
	last_button.tooltip_text = "最終フレーム"
	last_button.pressed.connect(_jump_preview.bind(maxi(0, count - 1)))
	controls.add_child(last_button)
	preview_label = Label.new()
	preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(preview_label)

	preview_timer = Timer.new()
	preview_timer.wait_time = 1.0 / float(fps)
	preview_timer.one_shot = true
	preview_timer.timeout.connect(_advance_preview_playback)
	preview_window.add_child(preview_timer)
	preview_step_timer = Timer.new()
	preview_step_timer.one_shot = true
	preview_step_timer.timeout.connect(_on_preview_step_repeat)
	preview_window.add_child(preview_step_timer)
	_show_preview_frame(0)
	preview_window.popup_centered()


func _show_preview_frame(index: int) -> void:
	if preview_frame_count <= 0 or not is_instance_valid(preview_texture):
		return
	preview_frame_index = clampi(index, 0, preview_frame_count - 1)
	var image := Image.load_from_file(preview_dir.path_join("frame_%08d.png" % preview_frame_index))
	if image == null or image.is_empty():
		return
	preview_texture.texture = ImageTexture.create_from_image(image)
	preview_slider.set_value_no_signal(preview_frame_index)
	preview_label.text = "フレーム %d / %d   時刻 %.3f 秒   %d FPS" % [
		preview_frame_index + 1, preview_frame_count,
		float(preview_frame_index) / float(preview_fps), preview_fps,
	]


func _step_preview(direction: int) -> void:
	_set_preview_playing(false)
	_show_preview_frame(preview_frame_index + direction)


func _jump_preview(index: int) -> void:
	_set_preview_playing(false)
	_show_preview_frame(index)


func _start_preview_step_hold(direction: int) -> void:
	preview_step_direction = direction
	_step_preview(direction)
	preview_step_timer.wait_time = PREVIEW_STEP_REPEAT_DELAY
	preview_step_timer.start()


func _stop_preview_step_hold() -> void:
	preview_step_direction = 0
	if is_instance_valid(preview_step_timer):
		preview_step_timer.stop()


func _on_preview_step_repeat() -> void:
	if preview_step_direction == 0:
		return
	_step_preview(preview_step_direction)
	preview_step_timer.wait_time = PREVIEW_STEP_REPEAT_INTERVAL
	preview_step_timer.start()


func _on_preview_slider_changed(value: float) -> void:
	_set_preview_playing(false)
	if is_instance_valid(preview_step_timer):
		preview_step_timer.stop()
	_show_preview_frame(int(value))


func _toggle_preview_playback() -> void:
	if preview_playing:
		_set_preview_playing(false)
	else:
		if preview_frame_index + 1 >= preview_frame_count:
			_show_preview_frame(0)
		_set_preview_playing(true)


func _set_preview_playing(enabled: bool) -> void:
	preview_playing = enabled
	if not is_instance_valid(preview_timer):
		return
	if enabled:
		preview_timer.start()
	else:
		preview_timer.stop()


func _advance_preview_playback() -> void:
	# 停止前にキューへ入っていたtimeoutが遅れて届いても進めない。
	if not preview_playing:
		return
	if preview_frame_index + 1 >= preview_frame_count:
		if preview_loop_enabled:
			_show_preview_frame(0)
			if preview_playing:
				preview_timer.start()
		else:
			_set_preview_playing(false)
		return
	_show_preview_frame(preview_frame_index + 1)
	if preview_playing:
		preview_timer.start()


func _on_preview_loop_toggled(enabled: bool) -> void:
	preview_loop_enabled = enabled


func _close_frame_preview() -> void:
	_set_preview_playing(false)
	if is_instance_valid(preview_window):
		preview_window.queue_free()
	preview_window = null
	preview_texture = null
	preview_slider = null
	preview_label = null
	preview_timer = null
	preview_step_timer = null
	preview_step_direction = 0
	if preview_delete_frames_on_close:
		_cleanup_frame_dir(preview_dir)
	preview_dir = ""


func _stop_with_error(message: String) -> void:
	recording = false
	_reset_recording_indicator()
	set_process(false)
	record_button.disabled = false
	stop_button.disabled = true
	_show_result(message, true)


func _update_recording_indicator(delta: float) -> void:
	recording_blink_elapsed += delta
	if recording_blink_elapsed < RECORDING_BLINK_INTERVAL:
		return
	recording_blink_elapsed = fmod(recording_blink_elapsed, RECORDING_BLINK_INTERVAL)
	recording_blink_on = not recording_blink_on
	_update_record_button_alpha(1.0 if recording_blink_on else 0.3)


func _reset_recording_indicator() -> void:
	recording_blink_elapsed = 0.0
	recording_blink_on = true
	_update_record_button_alpha(1.0)


func _update_record_button_alpha(alpha: float) -> void:
	if is_instance_valid(record_button):
		record_button.modulate.a = alpha


func _cleanup_frames() -> void:
	_cleanup_frame_dir(capture_dir)


func _cleanup_frame_dir(directory_path: String) -> void:
	if directory_path.is_empty():
		return
	var directory := DirAccess.open(directory_path)
	if directory == null:
		return
	for file_name: String in directory.get_files():
		directory.remove(file_name)
	DirAccess.remove_absolute(directory_path)


func _capture_scene_image() -> Image:
	var editor_interface := plugin_ref.get_editor_interface()
	if editor_interface.is_playing_scene():
		return _capture_embedded_game(editor_interface.get_base_control())
	var candidates: Array[Viewport] = []
	if editor_interface.has_method("get_editor_viewport_2d"):
		var viewport_2d := editor_interface.call("get_editor_viewport_2d") as Viewport
		if viewport_2d != null:
			candidates.append(viewport_2d)
	if editor_interface.has_method("get_editor_viewport_3d"):
		for index: int in range(4):
			var viewport_3d := editor_interface.call("get_editor_viewport_3d", index) as Viewport
			if viewport_3d != null:
				candidates.append(viewport_3d)
	var best: Viewport
	var best_area := 0
	for viewport: Viewport in candidates:
		var area: int = viewport.size.x * viewport.size.y
		if area > best_area and _is_visible(viewport):
			best = viewport
			best_area = area
	return best.get_texture().get_image() if best != null else null


func _capture_embedded_game(root: Node) -> Image:
	var control := _find_embedded_game_control(root)
	if control == null:
		return null
	var window := control.get_window()
	var screen_image := DisplayServer.screen_get_image(window.current_screen)
	if screen_image == null or screen_image.is_empty():
		return null
	var screen_origin := DisplayServer.screen_get_position(window.current_screen)
	var rect := control.get_global_rect()
	var crop := Rect2i(window.position + Vector2i(rect.position) - screen_origin, Vector2i(rect.size))
	crop = crop.intersection(Rect2i(Vector2i.ZERO, screen_image.get_size()))
	return screen_image.get_region(crop) if crop.has_area() else null


func _is_visible(viewport: Viewport) -> bool:
	var node := viewport.get_parent()
	while node != null:
		if node is CanvasItem and not (node as CanvasItem).is_visible_in_tree():
			return false
		node = node.get_parent()
	return viewport.size.x > 0 and viewport.size.y > 0


func _find_embedded_game_control(root: Node) -> Control:
	var candidates: Array[Control] = []
	_collect_embedded_game_controls(root, false, candidates)
	var target_width := float(ProjectSettings.get_setting("display/window/size/viewport_width", 1280))
	var target_height := float(ProjectSettings.get_setting("display/window/size/viewport_height", 720))
	var target_aspect := target_width / maxf(target_height, 1.0)
	var best: Control
	var best_score := -INF
	for control: Control in candidates:
		# 埋め込みゲームの外枠も16:9になる配置があるため、縦横比だけでは
		# ツールバー込みの親Controlを誤選択する。内側に十分大きい候補が
		# ある親は外枠とみなし、実際のゲーム描画領域を優先する。
		if _has_large_capture_descendant(control, candidates):
			continue
		var aspect := control.size.x / maxf(control.size.y, 1.0)
		var aspect_error := absf(aspect - target_aspect)
		# 外枠を除去した候補群では面積を優先し、近い面積の候補だけ
		# プロジェクトの画面縦横比で判定する。
		var score := control.size.x * control.size.y - aspect_error * 10000.0
		if score > best_score:
			best_score = score
			best = control
	return best


func _has_large_capture_descendant(control: Control, candidates: Array[Control]) -> bool:
	var minimum_width := control.size.x * 0.7
	var minimum_height := control.size.y * 0.7
	for candidate: Control in candidates:
		if candidate == control or not control.is_ancestor_of(candidate):
			continue
		if candidate.size.x >= minimum_width and candidate.size.y >= minimum_height:
			return true
	return false


func _collect_embedded_game_controls(node: Node, game_branch: bool, result: Array[Control]) -> void:
	var identity := (str(node.name) + " " + node.get_class()).to_lower()
	var in_game_branch := game_branch or "game" in identity or "embed" in identity
	if node is Control and in_game_branch:
		var control := node as Control
		if control.is_visible_in_tree() and control.size.x >= 320.0 and control.size.y >= 180.0:
			result.append(control)
	for child: Node in node.get_children():
		_collect_embedded_game_controls(child, in_game_branch, result)


func _get_scene_name() -> String:
	var root := plugin_ref.get_editor_interface().get_edited_scene_root()
	return str(root.name).validate_filename() if root != null else "untitled"


func _get_fps() -> int:
	return _normalize_fps(int(EditorInterface.get_editor_settings().get_setting(FPS_SETTING)))


func _normalize_fps(value: int) -> int:
	var closest: int = FPS_OPTIONS[0]
	var closest_distance := absi(value - closest)
	for option: int in FPS_OPTIONS:
		var distance := absi(value - option)
		if distance < closest_distance:
			closest = option
			closest_distance = distance
	return closest


func _get_output_width() -> int:
	var width := int(EditorInterface.get_editor_settings().get_setting(WIDTH_SETTING))
	return 0 if width <= 0 else clampi(width, 320, 7680) & ~1


func _get_output_height() -> int:
	var height := int(EditorInterface.get_editor_settings().get_setting(HEIGHT_SETTING))
	return 0 if height <= 0 else clampi(height, 180, 4320) & ~1


func _get_output_format() -> String:
	var format := str(EditorInterface.get_editor_settings().get_setting(FORMAT_SETTING)).to_lower()
	return format if format in ["gif", "mp4"] else "gif"


func _get_absolute_storage_path() -> String:
	var configured := str(EditorInterface.get_editor_settings().get_setting(STORAGE_SETTING)) \
		.strip_edges().replace("\\", "/").simplify_path()
	if configured.begins_with("res://"):
		return ProjectSettings.globalize_path(configured).simplify_path()
	if configured.is_absolute_path():
		return configured
	var godot_root := ProjectSettings.globalize_path("res://").simplify_path().get_base_dir()
	return godot_root.path_join(configured).simplify_path()


func _ensure_settings() -> void:
	var settings := EditorInterface.get_editor_settings()
	if not settings.has_setting(STORAGE_SETTING):
		settings.set_setting(STORAGE_SETTING, DEFAULT_STORAGE_PATH)
	if not settings.has_setting(FFMPEG_SETTING):
		settings.set_setting(FFMPEG_SETTING, "ffmpeg")
	if not settings.has_setting(FPS_SETTING):
		settings.set_setting(FPS_SETTING, 24)
	else:
		var saved_fps := int(settings.get_setting(FPS_SETTING))
		var normalized_fps := _normalize_fps(saved_fps)
		if saved_fps != normalized_fps:
			settings.set_setting(FPS_SETTING, normalized_fps)
	if not settings.has_setting(WIDTH_SETTING):
		settings.set_setting(WIDTH_SETTING, 0)
	if not settings.has_setting(HEIGHT_SETTING):
		settings.set_setting(HEIGHT_SETTING, 0)
	if not settings.has_setting(FORMAT_SETTING) or str(settings.get_setting(FORMAT_SETTING)) == "png":
		settings.set_setting(FORMAT_SETTING, "gif")


func _build_settings_window() -> void:
	settings_window = AcceptDialog.new()
	settings_window.title = "Editor Video Recorder 設定"
	settings_window.min_size = Vector2i(620, 370)
	settings_window.confirmed.connect(_save_settings)
	plugin_ref.get_editor_interface().get_base_control().add_child(settings_window)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	settings_window.add_child(content)
	var help := Label.new()
	help.text = "録画フレームはプロジェクト外へ一時保存し、GIF変換後にプレビューを閉じると削除します。\n出力幅・高さを両方0にすると撮影元の解像度を使用します。音声はありません。"
	content.add_child(help)
	storage_path_edit = _add_text_row(content, "保存先（Godot基準）:")
	ffmpeg_path_edit = _add_text_row(content, "FFmpeg実行ファイル:")
	format_option = _add_format_row(content)
	fps_option = _add_fps_row(content)
	width_spin = _add_number_row(content, "出力幅（0=撮影元）:", 0, 7680, 2)
	height_spin = _add_number_row(content, "出力高さ（0=撮影元）:", 0, 4320, 2)


func _add_text_row(parent: VBoxContainer, label_text: String) -> LineEdit:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = 180
	row.add_child(label)
	var edit := LineEdit.new()
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(edit)
	return edit


func _add_number_row(parent: VBoxContainer, label_text: String, minimum: float, maximum: float, step: float) -> SpinBox:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = 180
	row.add_child(label)
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = step
	row.add_child(spin)
	return spin


func _add_format_row(parent: VBoxContainer) -> OptionButton:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = "出力形式:"
	label.custom_minimum_size.x = 180
	row.add_child(label)
	var option := OptionButton.new()
	option.add_item("GIF（フレーム確認向け）", 0)
	option.add_item("MP4（動画向け）", 1)
	row.add_child(option)
	return option


func _add_fps_row(parent: VBoxContainer) -> OptionButton:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = "FPS:"
	label.custom_minimum_size.x = 180
	row.add_child(label)
	var option := OptionButton.new()
	for fps: int in FPS_OPTIONS:
		option.add_item("%d FPS" % fps, fps)
	row.add_child(option)
	return option


func open_settings() -> void:
	var settings := EditorInterface.get_editor_settings()
	storage_path_edit.text = str(settings.get_setting(STORAGE_SETTING))
	ffmpeg_path_edit.text = str(settings.get_setting(FFMPEG_SETTING))
	var output_format := _get_output_format()
	format_option.select(0 if output_format == "gif" else 1)
	fps_option.select(fps_option.get_item_index(_get_fps()))
	width_spin.value = int(settings.get_setting(WIDTH_SETTING))
	height_spin.value = int(settings.get_setting(HEIGHT_SETTING))
	settings_window.popup_centered()


func _save_settings() -> void:
	var settings := EditorInterface.get_editor_settings()
	settings.set_setting(STORAGE_SETTING, storage_path_edit.text.strip_edges().replace("\\", "/").simplify_path())
	settings.set_setting(FFMPEG_SETTING, ffmpeg_path_edit.text.strip_edges())
	settings.set_setting(FORMAT_SETTING, "gif" if format_option.selected == 0 else "mp4")
	settings.set_setting(FPS_SETTING, fps_option.get_selected_id())
	settings.set_setting(WIDTH_SETTING, int(width_spin.value))
	settings.set_setting(HEIGHT_SETTING, int(height_spin.value))


func _show_result(message: String, is_error: bool) -> void:
	if is_error:
		push_error("Editor Video Recorder: " + message)
	else:
		print("Editor Video Recorder: " + message)
	EditorInterface.get_editor_toaster().push_toast(message, EditorToaster.SEVERITY_ERROR if is_error else EditorToaster.SEVERITY_INFO)
