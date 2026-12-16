# STed2 plus for Mac - Rebuild & Restore & Feature expansion 
=============

2003 年から 2015 年までメンテナンスされていた「STed for Aqua」は実験的なリリースで、STed2 のすべての機能は入っていませんでした。最終版は Intel i386 のみに対応しており、現在の macOS では動きません。2025 年に、現代の環境（x86_64/arm64）へ向けた再構築を始めました。当初は個人的なフォークに過ぎませんでしたが、2026 年には AI によるコード解析を用いた、本格的な復元プロジェクトになっています。互換性は保ったうえで細かな拡張を加えたため、名称を「STed2 plus for Mac」と改めました。

## 機能
X68000 版がコンパニオンプログラム RCD.x を必要とし、UNIX 移植版が Timidity++ または aplaymidi と FluidSynth を必要としたのとは異なり、これは単体で動くアプリケーションです。シーケンサを内蔵し、2種類のシンセサイザを組み込んでいます。

#### シーケンサと STed2 のシステム
- ひとつのバイナリ(プログラムバンドル)の構成の中に、オールインワンのシーケンサー・音源・エフェクトが入ったシステムで、ファイルをインストールすればすぐに使用できます。プログラムサイズもUniversalバイナリでありながら4MB強ですので、フットプリントも小さく、起動も高速です
- MIDIクロックの同期機能を実装しました（マスター・スレーブ）。他のDAWとの同期や、外部シーケンサーやワークステーション、グルーブボックスとの同期が可能になっています
- RCP、R38、MIDファイルの入出力に追加して、レコンポーザー95/98のファイル、G36/G18のインポート、また現代の生成AIと連携できるABC記譜法のファイル(ABC)の入出力に対応しました。ABC は楽曲生成 AI「YuE2」やライブラリ「music21」で広く使われており、汎用の生成 AI（Gemini、ChatGPT、Grok など）に作曲を頼んだときにも出力できる形式です。AI の出力をテキストファイルとして保存し、拡張子を「.abc」にして読み込めます。複数トラックと GMの楽器割り当てを含む譜面を書き出すこともできます。
- オリジナルの STed2 は Roland GS と SC-55 / SC-88 / 88Pro / 8850 シリーズとの互換を主眼にしていました。この版では GM1、GM2、XG への対応を追加しています。さらに、GM 互換の音源チップ「DREAM SAM2695」にも対応しました。製造元の DREAM は、2020 年代に入っても GM チップを作り続けている唯一の会社です。
- X68000時代のシフトJISの2バイト文字前提ファイル処理や、UNIX版で混入した現代では陳腐化したNLSベースの古い日本語漢字コード処理を捨てて、UTF-8ベースの処理に刷新しました。このおかげで日本語ファイル、日本語フォルダ、文字化けしてしまったファイルからSTed2の起動も行えるようになりました。なお互換性のために、STedシステム内部と、MIDファイル、RCPファイル等のファイル内日本語はシフトJISのまま処理しています。
- 現代のAI解析を利用して、徹底的な脆弱性の追跡と排除、問題点を洗い出しました. 主にC言語ソース上に数多ある`long`型の`int32_t`型への置換による変数サイズの固定化と、バッファーオーバーフローを引き起こす可能性の高い`strcpy`関数のカウント数ストッパー付きへの変更などです。 また、ファイルシステムが現代化するにつれてファイル名PATHサイズが大きくなっていくのですが、小さなPATHサイズがハードコーディングしてある X68000時代からの未メンテナンスの配列を見つけ出して問題ないサイズに拡張する作業を行いました。この効果で、意図しないタイミングでのSTed2クラッシュが発生しなくなりました。この手のことはAIを使わないと解析不可能でした

#### DLS シンセと AMY シンセ
- 各種 SoundFont を読み込める Apple DLS シンセサイザ。macOS の所定のディレクトリ「~/Library/Audio/Sounds/Banks」にある拡張子 .sf2 または .dls のファイルが、一覧に表示されます。
- 「AMY」はオープンソースのシンセサイザで、JUNO-106 や DX7 互換の音を模倣でき、同時に 16 パートのマルチティンバー音源としても動作します。
- DLS シンセ 2 台と AMY シンセ 1 台のうちから選び、2 系統の MIDI 出力に割り当てることで、最大 2 台のシンセを同時に使えます。それぞれが 16 パートのマルチティンバー音源なので、合計で最大 32 パートを使えます。もちろん、MIDI 出力に並んでいる他の MIDI 機器へ送ることもできます。使っていない内蔵シンセは、切り離すと動作を止めるので、CPU を消費しません。
- AMY シンセは、画面を持たないヘッドレスのシンセサイザです。本来は音色を編集する過程も楽しいものですが、現在のリリースでは JUNO のプリセット 128 種と DX7 のプリセット 128 種から選ぶところまでに限っています。システムエクスクルーシブ（SysEx）は JUNO や DX7 とは異なるため、専用のエディタを作るか、元の SysEx との互換層を実装すれば、既存のエディタを使えるようにできます。これは今後の課題として残します。
- 集めてきた SoundFont に対応するパッチリストが無いと、STed2 では音色を選びにくい、という問題に対して、SF2 ファイルを解析して STed2 の音源定義ファイルを自動生成するメニューコマンドを追加しました。さらに、MIDI ポート A と B で別の SoundFont を読み込む場合に備え、UNIT SEL を拡張し、ポートごとに独立した音源設定を持てるようにしました。SF2 の解析には、オープンソースの TinySoundFont を使っています。

#### 追加のトータルエフェクト
- 統合ミキサーと、一式のトータルエフェクトを内蔵しています。DLS シンセから送られるリバーブバスに加え、2 台のシンセのバランスを取るミキサー、その後段のトータルエフェクト 3 種、最後にマスターボリュームがあります。マスタリングを想定したもので、耳にきつく聴こえがちな SoundFont を整えるためのものです。構成は High / Low の EQ、リバーブ、リミッタで、いずれも macOS に内蔵されたモジュールを使っています。音量を含め、これらの設定は MIDI からは操作できません。無効にもできるので、好みに応じて使ってください。

#### 各種設定のヴィジュアライズ化とヘルプシステムの強化
- 元来テキストファイルを修正して行っていた設定のうち、GUI化できるものを別ウィンドウに出すようにしてUXの向上を目指しています。文字フォントの交換、カラー調整のGUI化、多様な画面拡大率の調整などです。
- ヘルプシステムの強化を行いました。ヒントブラウザはそのままなのですが、キーボードビューアによるX68000代替キーの確認、コマンド・チートシートウィンドウによる、今使えるショートカットキーの表示などです

#### 必要な macOS のバージョン
- Intel と Apple Silicon に対応しています。
- 最小システム要件：macOS 12 Monterey、メモリ4GB、ディスプレイ解像度1366x768、Core i5。MacBook Air A1465（11インチ、Early 2015）での動作確認済み。
- 推奨システム要件：macOS 12 Monterey以降／Appleシリコン（M1以降）

## 短期の目標
第一の目的は、現代の macOS 上で STed2 の機能を復元することです。復元したソフトウェアが、X68000 版の STed2 と同じように、再生、入力、録音のできるシーケンサとして動作することを目指しています。

## 中長期の目標
このプロジェクトを土台に、他のオペレーティングシステムへの対応を広げることを目指しています。ハードウェアとアプリケーションの間にハードウェア抽象化層（HAL）を置き、さまざまな環境で動く移植しやすいシステムにすることを計画しています。



yosogawa@gmail.com - Yoshinori Ogawa


=========================================================

## 以前のメンテナ、永田央さんによる 2003 年のコメント

STed for Aqua
=============

  これは MIDI シーケンサ「STed2」を、実験的に Cocoa / Mac OS X へ移植したものです。
現在の版はかろうじて動作する程度で、特に MIDI 対応は実用には程遠い状態です。
提案やパッチを歓迎します。
  私が作成したファイル（「aqua」ディレクトリ内のもの）は GPL2 で配布します。
  オリジナルの STed2 と、その X Window 版については、「README」を参照してください。

  June 1, 2003. Toshi Nagata <alchemist_n@nifty.com>


=============

<details>
<summary>English Description</summary>

"STed for Aqua," which was maintained between 2003 and 2015, was an experimental release and did not include the full feature set of STed2. Its final version only supported the Intel i386 architecture, making it incompatible with modern macOS. In 2025, I began the process of rebuilding it for contemporary environments (x86_64/arm64). Initially, this existed merely as a personal fork, but as of 2026, it has evolved into a full-scale restoration project, leveraging AI-powered code analysis. Although compatibility has been preserved, the addition of various minor enhancements has led me to rename it "STed2 plus for Mac."

## Features:
Unlike the original X68000 version, which required the companion program RCD.x, and the UNIX port version, which required support for Timidity++ or aplaymidi+FluidSynth, This is a self-contained software application.  It includes a built-in sequencer and integrates two types of synthesizers.

#### Sequencer & STed2 system
- Compatible with macOS 12 Monterey or later. It supports both Intel 64-bit and Apple Silicon architectures. 
The minimum system requirements are: macOS 12 Monterey, 4GB of RAM, a display resolution of 1366x768, and a Core i5 processor. 
It has been verified to work on a MacBook Air A1465 (11-inch, Early 2015). It should also run without any issues on Macs equipped with Apple Silicon.
- This is an all-in-one system—containing a sequencer, sound engine, and effects—packaged as a single binary (program bundle); simply install the file, and it is ready for immediate use.
- We have implemented MIDI clock synchronization (master/slave). This enables synchronization with other DAWs, as well as with external sequencers, workstations, and grooveboxes.
- In addition to supporting the input and output of RCP, R38, and MID files, we have added support for ReComposer 95/98 files, G36/G18 file imports, and the ABC notation format—which enables integration with modern generative AI. The ABC format is widely used by tools such as the music-generation AI "YuE2" and the "music21" library; it is also a format that general-purpose generative AIs (like Gemini, ChatGPT, or Grok) can produce when asked to compose music. You can simply save the AI's output as a text file, assign it the ".abc" file extension, and then import it. The software can export scores that include multiple tracks and GM (General MIDI) instrument mappings.
- While the original STed2 focused primarily on compatibility with the Roland GS and SC-55/SC-88/88Pro/8850 series, this version adds support for GM1, GM2, and XG. Furthermore, it now supports the "DREAM SAM2695"—a GM-compatible sound chip. Its manufacturer, DREAM, remains the only company still producing GM chips well into the 2020s.
- We have overhauled the system to use UTF-8-based processing, moving away from the legacy Shift-JIS 2-byte character handling—a relic of the X68000 era—as well as the outdated, NLS-based Japanese character encoding methods that were introduced in the UNIX version and have since become obsolete. As a result, it is now possible to work with files and folders containing Japanese characters, and even launch STed2 from files whose filenames have become garbled due to encoding issues. Note that, for the sake of compatibility, the internal STed system—as well as Japanese text within files such as MID and RCP files—continues to be processed using Shift-JIS.
- We utilized modern AI analysis to conduct a thorough process of tracking down and eliminating vulnerabilities. This included standardizing variable sizes—such as replacing `long` types with `int32_t`—and modifying `strcpy` calls to include length-limiting safeguards. Furthermore, we identified long-neglected arrays—dating back to the X68000 era—that contained hard-coded, overly small buffer sizes, and expanded them to ensure they are sufficiently large and secure. This effect has eliminated the occurrence of STed2 crashes at unintended moments. 

#### DLS synth & AMY synth
- Apple DLS synthesizer that supports the installation of various SoundFonts. Files with the .sf2 or .dls extension located in the official macOS directory “~/Library/Audio/Sounds/Banks” will appear in the list.
- "AMY," an open-source synthesizer capable of emulating the sounds of synthesizers compatible with the JUNO-106 and DX7, while also functioning as a 16-part multitimbral sound engine.
- You can use up to two synths simultaneously—chosen from two DLS synths and one AMY synth—by assigning each to one of the two available MIDI outputs. Since each synth is a 16-part multitimbral sound source, you can utilize a total of up to 32 parts. Naturally, you can also route these to other MIDI devices listed under the MIDI outputs. Any built-in synth that is not in use will stop functioning when disconnected, ensuring it consumes no CPU resources.
- The AMY synth is a "headless" synthesizer. While one would typically enjoy the process of editing sounds, the current release is limited to selecting from 128 JUNO presets and 128 DX7 presets. Since the System Exclusive (SysEx) messages differ from those of the JUNO or DX7, it would be possible to enable the use of existing editors by developing a custom editor or implementing a compatibility layer for the original SysEx protocols; however, I will leave this as a task for future development.
- To address the issue where selecting instrument patches in STed2 is difficult when using collected SoundFonts that lack a corresponding patch list, I have added a menu command that parses SF2 files and automatically generates STed2 instrument definition files. Furthermore, to accommodate scenarios where different SoundFonts are loaded for MIDI ports A and B, I have expanded the "UNIT SEL" function, allowing for independent instrument configurations for each port. The open-source TinySoundFont package is utilized as the SF2 file parser.

#### Additional "Total" effects
- An integrated mixer and a set of "total effects" have been included. In addition to a reverb bus routed from the DLS synth, there is a mixer to balance the two synths, followed by three total effect modules and a final master volume control. These were chosen with mastering in mind—specifically to help tame SoundFonts that might otherwise sound harsh to the ears. The components—High/Low EQ, reverb, and a limiter—all utilize modules built into macOS. Please note that these settings, including the volume, cannot be controlled via MIDI. They can also be disabled, so feel free to use them as you prefer.

#### Visualization of Settings and Enhancement of the Help System
- We are improving the user experience (UX) by moving various settings—previously managed by editing text files—into separate GUI windows. This includes options such as changing fonts, adjusting color settings, and configuring various screen scaling levels.
- The help system has also been enhanced. While the existing "hint browser" remains, we have added a keyboard viewer—allowing users to check key mappings for the X68000—and a command cheat-sheet window that displays the keyboard shortcuts currently available for use.

#### Requirement macOS version
- Compatible with both Intel and Apple Silicon.
- Minimum System Requirements:　　　macOS 12 Monterey, memory 4GB, display 1366x768, Core i5, Tested and working on MacBook Air A1465　(11-inch, Early 2015)
- Recommended System Requirements:　macOS 12 Monterey or newer / Apple silicon (M1 or later)

## Short-term goal:
The primary objective is to restore the full functionality of STed2 on modern macOS. The goal is for the restored software to operate as a fully functional sequencer—supporting playback, input, and recording—just as the original X68000 version of STed2 did.

## Medium- to long-term goals:
Building upon this project, I aim to extend support to other operating systems. I plan to implement a hardware abstraction layer (HAL) between the hardware and the application, transforming the software into a portable system capable of running in a variety of environments.



yosogawa@gmail.com - Yoshinori Ogawa


=========================================================

## Comments from the former maintainer, Toshi Nagata, dating back to 2003

STed for Aqua
=============

  This is an experimental Cocoa/Mac OS X port of a MIDI sequencer "STed2".
The present version is barely functioinal; in particular, MIDI support is 
far from being useful. Any suggestions or patches are welcome.
  The files I have created (those in the "aqua" directories) are distributed 
with GPL2.
  For the original STed2 and its X Window version, see the "README" file.

  June 1, 2003. Toshi Nagata <alchemist_n@nifty.com>

</details>
