<div align="center">

<img src="docs/icon.png" width="128" alt="SiliconSpeech icon">

# SiliconSpeech

**Native, private dictation for Mac. Built for Apple silicon with MLX.**

Press a shortcut, talk, and the text appears in whatever app you're using.

[![macOS 27+](https://img.shields.io/badge/macOS-27%2B-black?logo=apple)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue)](LICENSE)

</div>

## What it does

- **Runs on your Mac.** Speech never leaves the computer. The network is only used to download models.
- **All Swift.** SwiftUI, Liquid Glass and [MLX](https://github.com/ml-explore/mlx-swift) on the GPU. No Python and no web views.
- **Very accurate.** SiliconSpeech is built around [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0), the recommended model. It knows 14 languages and writes clean text without "um" and repeated words.
- **Doesn't make you wait.** The default model works more than 20 times faster than real time on an M1 Pro, and long dictations are transcribed in parts while you're still talking.
- **Shows the text as you talk** in a small glass pill that never takes the focus from your app.
- **Leaves your clipboard alone.** What you had copied is normally put back after the text was pasted.
- **Other models if you need them:** Whisper, Qwen3-ASR, Parakeet, Voxtral, or a compatible MLX model from Hugging Face.
- **A dictionary** for names and words the model keeps getting wrong, and a searchable history.

## Using it

| | |
|---|---|
| **Tap left ⌃ + left ⌥** | Start, and tap again to finish |
| **Hold left ⌃ + left ⌥** | Talk, and let go to finish |
| **esc** | Cancel |

You can change the shortcut in Settings. Left and right modifier keys count as different keys, so right ⌥ stays free for typing letters like ó and ł. If you use VoiceOver, pick another shortcut, because ⌃⌥ is VoiceOver's own.

## Choosing a model

**For most people, the right choice is Cohere Transcribe 2.** It's the default, and the model SiliconSpeech is tuned and tested with.

| Model | Choose it if |
|---|---|
| **Cohere Transcribe 2** (recommended) | You speak one of its 14 languages |
| **Cohere Transcribe 2 Nano** | Your Mac has 8 GB of memory |
| **Whisper Large v3 Turbo** | You need a language that Cohere doesn't know |

Qwen3-ASR, Parakeet, Voxtral and compatible MLX models from Hugging Face can be used too, but have had little or no testing.

## Requirements

- A Mac with Apple silicon
- macOS 27 or later
- About 4.5 GB of free memory for the default model, or about 1 GB for Cohere Transcribe 2 Nano

## Installing

1. Download `SiliconSpeech.zip` from the [latest release](https://github.com/PotatoWareGit/SiliconSpeech/releases/latest), open it and move SiliconSpeech to Applications.
2. Open it. macOS will say that it can't check the app, because it isn't notarized by Apple.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.
4. Allow the two permissions, download a model, and start talking.

If you'd rather not trust a download, build it yourself.

## Building

You need Xcode 27.3 or later, its Metal Toolchain and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodebuild -downloadComponent MetalToolchain
brew install xcodegen
git clone https://github.com/PotatoWareGit/SiliconSpeech.git
cd SiliconSpeech
Scripts/make-certificate.sh
Scripts/build.sh --install
```

`make-certificate.sh` is optional. It creates a signing certificate that stays on your Mac, so macOS doesn't ask for permissions again after every build.

Build with the script rather than straight from Xcode. MLX needs exact Metal math, and the script passes that setting on to the packages as well.

SiliconSpeech asks for two permissions: **Microphone**, to hear you, and **Accessibility**, to notice the shortcut and put the text into other apps.

## Built with

- [mlx-audio-swift](https://github.com/Blaizzy/mlx-audio-swift) and [MLX Swift](https://github.com/ml-explore/mlx-swift)
- [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) by Cohere Labs

The licenses of all libraries are in [Acknowledgements.txt](Resources/Acknowledgements.txt).
Models have their own licenses, which you'll find on their Hugging Face pages.

## License

Copyright © 2027 PotatoWareGit. Licensed under the [GNU Affero General Public License v3.0](LICENSE).

SiliconSpeech is an independent project and isn't affiliated with Apple or Cohere.

## Star history

<a href="https://www.star-history.com/#PotatoWareGit/SiliconSpeech&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=PotatoWareGit/SiliconSpeech&type=Date&theme=dark">
    <img alt="Star history of SiliconSpeech" src="https://api.star-history.com/svg?repos=PotatoWareGit/SiliconSpeech&type=Date">
  </picture>
</a>
