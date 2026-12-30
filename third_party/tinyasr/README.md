TinyASR by Dmytro Karaush / Telegram Messenger — Apache License 2.0.
Upstream: https://github.com/dkaraush/tinyasr
Pinned source and model revision: c2e03f26442ab2e4b9e14c3919a85eede2f86d84
Model card: https://huggingface.co/TelegramMessenger/TinyASR

The source, en/ru/uk model and Silero VAD are fetched by tools/build-tinyasr.sh
at build time. The upstream model card identifies the VAD as Silero VAD (MIT),
https://github.com/snakers4/silero-vad. See upstream model card for training
attribution (YODAS v3, CC BY 3.0). Voice recordings are not distributed or sent
by the inference runtime. Kachat's own wrapper remains AGPL-3.0.

Optional host inference tests use generated English PCM and the public FLEURS
Russian validation audio (google/fleurs, ru_ru, validation row 0, CC BY 4.0),
provided via environment variables. No speech recording or dataset is packaged.
