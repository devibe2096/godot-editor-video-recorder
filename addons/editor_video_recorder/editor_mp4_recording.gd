@tool
class_name EditorMp4Recording
extends Resource
## Godot標準では認識されないMP4をFileSystemへ表示するための軽量な参照Resource。

@export_file("*.mp4") var source_path := ""
@export_multiline var usage_note := "外部MP4ファイルです。FileSystemでダブルクリックするとフレーム確認プレビューを開きます。"
