
# STed2 plus for Mac - Rebuild & Restore & Feature expansion 
=============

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
