# 实时语音流分析工具调研（2026-12-22）

> 调研时为 Presenter（教会直播，普通话讲道 → 英文字幕，macOS / Swift）做的，结论对其他项目也适用。
> 数据来自 2026-12 的网页搜索，**多数性能与价格是厂商自己的说法**，没有找到独立的普通话评测。用之前先用自己的音频实测，价格以官网为准。

## 一句话结论

- **Claude 不能做语音识别**：Claude API 只收文字、图片、PDF，没有音频输入（2026-12 查官方文档确认）。Claude 应用里的麦克风按钮是应用自带的听写，不对外开放。Claude 适合做识别**之后**的文字处理：纠错、按术语表翻译、总结。
- **本机方案（Swift / Apple）**：Apple `SpeechAnalyzer` 负责识别，**FluidAudio** 负责区分发言人和声纹识别，两者按时间对齐。不联网，也不花钱。
- **云端方案**：**Soniox** 一路音频同时给出中文文字、发言人标签和中译英（官方说法：实时每小时 $0.12，含区分发言人）。要联网，直播时必须有本机后备。

## 概念：“声音指纹”指的是三种不同的功能

| 功能 | 英文 | 做什么 |
|---|---|---|
| 说话人分离 | speaker diarization | 区分“说话人 1、说话人 2”，不知道是谁 |
| 声纹识别 | speaker identification / verification | 先录一段某人的声音，之后认出是谁 |
| 音频指纹 | audio fingerprinting | 认出正在放的是哪首歌（类似 Shazam） |

## 云端服务（都能实时识别普通话）

| 服务 | 实时区分发言人 | 声纹识别 | 实时翻译 | 说明 |
|---|---|---|---|---|
| Soniox | ✅ 最多 15 人 | ❌ | ✅ 中→英，翻译结果也带发言人标签 | 实时每小时 $0.12，含区分发言人；实时标签偶尔会先错后改；中文和方言在同一个模型里 |
| Speechmatics | ✅（旧文档说只在录音文件版有，新文档说实时也有） | ❌ | ✅ 30 多种语言 | 没查到翻译结果是否保留发言人标签 |
| AssemblyAI | ✅ `speaker_labels: true`，推荐用 STT-3.7-Realtime 模型 | ❌ | — | 中文从 2024-05 起支持区分发言人 |
| Deepgram | ✅ 用 `diarize_model` 选模型 | ❌ | — | 用 `language=zh-CN`，普通话走 Nova 系列模型 |
| Gladia | ✅（官方价格页列为附加项；竞争对手说没有） | ❌ | ✅ | 实时 0.68€/小时 + 区分发言人 0.11€/小时；没查到是否明确支持普通话 |
| Azure Speech | ✅ ConversationTranscriber，只给 Guest-1/2 这类标签 | ❌ 声纹识别 2025-09-30 已停用，没有替代 | ✅ | |
| AWS Transcribe | ✅ 最多 5 人 | ❌ | — | 没确认 zh-CN 实时能不能区分发言人 |
| Google Chirp 3 | ❌ 只有录音文件版能区分 | ❌ | — | |
| 阿里云 Fun-ASR | ❌ 只有录音文件版（fun-asr、fun-asr-mtl）能区分 | 没查到 | — | 中文、方言、热词很强，用 WebSocket 和 DashScope SDK 接入 |
| pyannoteAI | ✅ Live-1，约 0.3 秒延迟 | ✅ 有声纹（Precision-2），但目前只能处理录音文件，实时流里能不能用没查到 | — | 只区分发言人，不做识别，要和识别服务配合；16 kHz 单声道，每块 100 毫秒 |
| 讯飞 SparkAudio 1.0 | 官方说支持区分发言人 | 没查到 | ✅ | 实时接口的参数没核实 |

## 本机方案

| 工具 | 语言 / 平台 | 能做什么 | 说明 |
|---|---|---|---|
| **FluidAudio**（FluidInference/FluidAudio） | Swift，CoreML，跑在 Apple 神经网络引擎上 | 实时区分发言人（Sortformer 模型，延迟约 1 秒；LS-EEND 模型）；`SpeakerManager` 记住每个人的声音特征，保持同一个编号，可以做声纹识别 | 已经有人把它和 Apple `SpeechAnalyzer` 配在一起用：按时间把发言人对到识别出的句子上。**Mac / iOS 项目首选** |
| sherpa-onnx（k2-fsa） | C++，有 Swift、Python、Go 等接口 | 实时识别（有 `streaming-zipformer-bilingual-zh-en` 中英双语模型）、说话人分离、声纹识别 | 功能最全；iOS 要自己从源码编译 |
| Argmax WhisperKit / SpeakerKit | Swift | 免费版：基于 pyannote 区分录音里的发言人；Pro 版：实时识别带发言人 | 实时功能要付费 |
| FunASR + CAM++ / 3D-Speaker（阿里开源） | Python | `paraformer-zh-streaming` 实时识别（显示粒度 600 毫秒）；CAM++ 做声纹识别和说话人分离 | 中文效果最好；要在本机另跑 Python 服务；示例里 CAM++ 是配录音文件版模型用的 |
| pyannote.audio / diart | Python | 区分发言人（diart 是实时版） | |
| NVIDIA Streaming Sortformer / Nemotron | Python，NeMo | 实时区分发言人 | 要 NVIDIA 显卡；FluidAudio 有它的 CoreML 版 |
| Apple SpeechAnalyzer | Swift，macOS 26 起 | 只做识别 | **不能区分发言人**；论坛上有人说 WWDC 2026 也没提，没查到官方确认 |

## 其他分析

- **认出歌曲**：ACRCloud 支持直播流。现场演唱要选“翻唱/现场演唱”模式，因为普通音频指纹只能认出完全相同的录音版本。
- **翻译、纠错**：识别出文字后交给 Claude，可以带术语表和上下文。比 Apple Translation 灵活，但要联网，每句大约多 1–2 秒。
- **语言识别、自动标点、热词**：多数云服务都有。

## 选型建议

1. **要离线、零成本、Swift 项目**：Apple SpeechAnalyzer（识别）+ FluidAudio（发言人）+ 可选 Claude（翻译和纠错，配本机 Apple Translation 当后备）。
2. **能联网、要一站式**：Soniox（识别 + 发言人 + 翻译一起做）；备选 Speechmatics。
3. **中文为主、能跑 Python 服务**：FunASR + CAM++。
4. **要认出是谁（不只是区分 1/2/3）**：本机用 FluidAudio 或 sherpa-onnx 录入声纹；云端只有 pyannoteAI 有声纹（实时能不能用未确认）。Azure 的声纹识别已停用。
5. **声纹属于个人生物特征**：先征得本人同意；声纹尽量存本机。
6. **直播或现场**：任何云端方案都要有本机后备；用自己的真实录音测识别准确度和发言人区分效果。

## 来源

- AssemblyAI：2026 实时语音识别 API 比较 https://www.assemblyai.com/blog/best-api-models-for-real-time-speech-recognition-and-transcription
- Modulate：语音识别 API 比较 https://www.modulate.ai/blog/best-speech-to-text-apis
- Gladia：语音识别 API 比较 https://www.gladia.io/blog/best-speech-to-text-apis
- Soniox 区分发言人 https://soniox.com/speech-to-text/features/diarization
- Soniox 实时翻译 https://soniox.com/docs/stt/rt/real-time-translation
- Soniox 中译英 https://soniox.com/speech-translation/chinese/english
- Speechmatics 实时区分发言人 https://docs.speechmatics.com/speech-to-text/realtime/realtime-diarization
- Speechmatics 普通话 https://www.speechmatics.com/speech-to-text/mandarin
- AssemblyAI 实时区分发言人 https://www.assemblyai.com/docs/streaming/diarization-and-multichannel
- Deepgram 普通话 https://deepgram.com/product/speech-to-text/mandarin
- Gladia 价格 https://www.gladia.io/pricing.md
- Azure 声纹识别停用说明 https://learn.microsoft.com/en-us/azure/cognitive-services/speaker-recognition/home
- Azure 实时区分发言人 https://learn.microsoft.com/en-us/azure/ai-services/speech-service/get-started-stt-diarization
- AWS Transcribe 实时区分发言人 https://docs.aws.amazon.com/transcribe/latest/dg/conversation-diarization-streaming-med.html
- 阿里云 实时语音识别 https://help.aliyun.com/zh/model-studio/real-time-speech-recognition
- 阿里云 语音识别模型选型 https://help.aliyun.com/zh/model-studio/asr-model/
- pyannoteAI 实时 https://docs.pyannote.ai/tutorials/streaming-real-time
- pyannoteAI 模型说明 https://www.pyannote.ai/md/models
- 讯飞 SparkAudio https://tech.ifeng.com/c/8y04QwiRLOP
- FluidAudio https://github.com/FluidInference/FluidAudio
- FluidAudio 实时区分发言人模型 https://huggingface.co/FluidInference/diar-streaming-sortformer-coreml
- sherpa-onnx https://github.com/k2-fsa/sherpa-onnx
- Argmax SpeakerKit https://www.argmaxinc.com/blog/speakerkit
- Argmax 开源 SDK https://raw.githubusercontent.com/argmaxinc/argmax-oss-swift/HEAD/README.md
- Apple 论坛：'27 有没有原生区分发言人 https://developer.apple.com/forums/thread/829751
- Apple 论坛：SpeechAnalyzer 实时语音输入 https://developer.apple.com/forums/thread/819555
- FunASR CAM++ https://huggingface.co/funasr/campplus
- 3D-Speaker https://github.com/modelscope/3D-Speaker
- ACRCloud 识别音乐 https://docs.acrcloud.com/tutorials/recognize-music
- Claude 功能总览（确认没有音频输入）https://platform.claude.com/docs/en/build-with-claude/overview
