@tool
extends EditorPlugin
## Editor Video Recorder の入口。録画本体(recorder.gd)を生成し、
## GIF/MP4をFileSystemドックに表示するためのインポーターと設定メニューを登録する。

const Recorder = preload("res://addons/editor_video_recorder/recorder.gd")
const GifImporter = preload("res://addons/editor_video_recorder/editor_gif_recording_importer.gd")
const Mp4Importer = preload("res://addons/editor_video_recorder/editor_mp4_recording_importer.gd")
const SETTINGS_MENU := "Editor Video Recorder Settings..."

var recorder: Node
var gif_importer: EditorImportPlugin
var mp4_importer: EditorImportPlugin


func _enter_tree() -> void:
	gif_importer = GifImporter.new()
	add_import_plugin(gif_importer)
	mp4_importer = Mp4Importer.new()
	add_import_plugin(mp4_importer)
	recorder = Recorder.new()
	recorder.name = "EditorVideoRecorder"
	# recorder.gd は _ready で plugin_ref を使うため、add_child より前に渡す。
	recorder.plugin_ref = self
	add_child(recorder)
	add_tool_menu_item(SETTINGS_MENU, _open_settings)


func _exit_tree() -> void:
	remove_tool_menu_item(SETTINGS_MENU)
	if is_instance_valid(recorder):
		recorder.queue_free()
	recorder = null
	remove_import_plugin(gif_importer)
	remove_import_plugin(mp4_importer)
	gif_importer = null
	mp4_importer = null


func _open_settings() -> void:
	if is_instance_valid(recorder):
		recorder.open_settings()
