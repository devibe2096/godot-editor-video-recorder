# Editor Video Recorder

[日本語](#日本語) | [English](#english)

## 日本語

Godot 4 のエディター拡張（プラグイン）です。

- エディターの画面や実行中のゲームを、ツールバーのボタン1つで録画できます
- 録画したあと、1フレームずつ（コマ送りで）見返せます
- 一瞬しか起きないエフェクトの崩れや、アニメーションのつなぎ目の不具合を見つけるために作りました

### スクリーンショット

録画後に開く「録画フレーム確認」ウィンドウです（コマ送り・スライダー・フレーム番号）。

![録画フレーム確認ウィンドウ（コマ送り・スライダー・フレーム番号）](docs/preview.png)

ツールバーの ● で録画を始め、■ で止めてコマ送りで確認する流れです（同梱のデモシーンを録画した例）。

![● で録画、■ で停止してフレーム確認ウィンドウでコマ送りする様子](docs/demo.webp)

### 使い方

動作環境: Godot 4.8 で動作確認（`project.godot` の設定による）。Windows で確認しています。音声は録音しません。動画への変換に [FFmpeg](https://ffmpeg.org/) が必要です。

インストール:

1. FFmpeg をインストールします（例: `winget install Gyan.FFmpeg`）。
2. このリポジトリの `addons/editor_video_recorder/` を、自分のプロジェクトの `addons/` フォルダーにコピーします。
3. 「プロジェクト → プロジェクト設定 → プラグイン」で「Editor Video Recorder」を有効にします。
4. エディター上部のツールバーに ● と ■ のボタンが表示されます。

操作:

1. 録りたい画面を出します（シーンを実行して Game タブに表示する、または 2D・3D ビューを開く）。
2. ● を押して録画を開始します。
3. ■ を押して停止します。GIF または MP4 への変換がバックグラウンドで始まります。
4. 変換が終わると「録画フレーム確認」ウィンドウが開き、コマ送りやスライダーで確認できます。
5. 保存した `.gif` / `.mp4` は、FileSystem ドックでダブルクリックするとあとから開き直せます。

保存先・FFmpeg の場所・出力形式（GIF / MP4）・FPS・出力サイズは、「プロジェクト → ツール → Editor Video Recorder Settings...」で変更できます。

このリポジトリ自体がデモ用の Godot プロジェクトです。`demo/demo_spin.tscn` を開くとエディターの 2D ビューで四角形が回るので、すぐに録画を試せます。

### 使った技術

- GDScript（Godot のスクリプト言語）。エディター拡張（`EditorPlugin`）として実装
- FFmpeg（外部コマンド）で GIF / MP4 に変換
- 変換は別スレッドで実行し、録画中・変換中にエディターが重くなりにくいようにしています
- ライセンス: MIT（[LICENSE](LICENSE)）

---

## English

A Godot 4 editor plugin.

- Record the editor view or the running game with one toolbar button.
- Review the recording frame by frame afterwards.
- Made to find problems that are hard to see by eye, such as effects that flash for a single frame or glitches at animation transitions.

### Screenshots

The "frame review" window that opens after recording (step buttons, slider, frame number).

![Frame review window with step buttons, slider and frame number](docs/preview.png)

Start recording with the toolbar circle button, stop with the square button, then step through the frames (recording of the bundled demo scene).

![Recording with the toolbar button, stopping, and stepping through frames in the review window](docs/demo.webp)

### Usage

Requirements: tested with Godot 4.8 (as set in `project.godot`) on Windows. Audio is not recorded. [FFmpeg](https://ffmpeg.org/) is required for converting to video.

Installation:

1. Install FFmpeg (for example: `winget install Gyan.FFmpeg`).
2. Copy `addons/editor_video_recorder/` from this repository into your project's `addons/` folder.
3. In Project > Project Settings > Plugins, enable "Editor Video Recorder".
4. Record and stop buttons appear in the editor's top toolbar.

Operation:

1. Show the screen you want to record (run a scene and view the Game tab, or open the 2D / 3D view).
2. Press the record button.
3. Press the stop button. Conversion to GIF or MP4 starts in the background.
4. When it finishes, the frame review window opens; step through frames with the buttons or the slider.
5. Saved `.gif` / `.mp4` files can be reopened by double-clicking them in the FileSystem dock.

Save location, FFmpeg path, output format (GIF / MP4), FPS and output size can be changed in Project > Tools > Editor Video Recorder Settings...

This repository is itself a small Godot demo project. Opening `demo/demo_spin.tscn` shows a spinning square in the 2D view, so you can try recording right away.

### Technology

- GDScript (Godot's scripting language), implemented as an editor plugin (`EditorPlugin`)
- FFmpeg (external command-line tool) for GIF / MP4 conversion
- Conversion runs on a separate thread to keep the editor responsive
- License: MIT ([LICENSE](LICENSE))
