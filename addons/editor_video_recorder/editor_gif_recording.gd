@tool
class_name EditorGifRecording
extends Resource
## Godot標準では認識されないGIFをFileSystemへ表示するための軽量な参照Resource。

@export_file("*.gif") var source_path := ""
@export_multiline var usage_note := "外部GIFファイルです。録画完了直後の1フレーム確認はEditor Video Recorderのプレビューを使用してください。"
