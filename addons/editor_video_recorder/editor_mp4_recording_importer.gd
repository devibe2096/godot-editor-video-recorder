@tool
extends EditorImportPlugin
## .mp4をFileSystemドックで認識させ、元ファイルへの参照Resourceとしてインポートする。

const Mp4Recording = preload("res://addons/editor_video_recorder/editor_mp4_recording.gd")


func _get_importer_name() -> String:
	return "editor_video_recorder.mp4_recording"


func _get_visible_name() -> String:
	return "MP4 Recording"


func _get_recognized_extensions() -> PackedStringArray:
	return PackedStringArray(["mp4"])


func _get_save_extension() -> String:
	return "tres"


func _get_resource_type() -> String:
	return "EditorMp4Recording"


func _get_preset_count() -> int:
	return 1


func _get_preset_name(_preset_index: int) -> String:
	return "Default"


func _get_import_options(_path: String, _preset_index: int) -> Array[Dictionary]:
	return []


func _get_import_order() -> int:
	return 0


func _get_priority() -> float:
	return 1.0


func _import(
	source_file: String,
	save_path: String,
	_options: Dictionary,
	_platform_variants: Array[String],
	_gen_files: Array[String]
) -> Error:
	var recording := Mp4Recording.new() as EditorMp4Recording
	recording.source_path = source_file
	return ResourceSaver.save(recording, "%s.%s" % [save_path, _get_save_extension()])
