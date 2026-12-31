# kachat

An independent Android messenger based on Nymchat, with built-in Tor, external
proxies and local chat organization.

**Based on Nymchat by 21 Million LLC** — https://github.com/Spl0itable/NYM.
This is a modified fork, not an official NYM release. Original notices and
AGPL-3.0 terms are retained in [LICENSE](LICENSE) and [NOTICE](NOTICE).

## Android client

- Android 10+; arm64-v8a, armeabi-v7a and x86_64.
- NYM messaging, media, groups, identity formats and encryption.
- Built-in Tor (Arti and lyrebird), with obfs4, WebTunnel and Snowflake bridges
  and bootstrap progress. Bridge availability depends on the network and service.
- Explicit, persistent route selection: an unavailable selected Tor or external
  proxy route blocks routed traffic rather than silently falling back to direct.
  Direct mode requires an explicit selection.
- External HTTP/HTTPS CONNECT and SOCKS5 proxies; URI/plain-address and Telegram
  SOCKS imports. MTProto and Shadowsocks are separate unsupported protocols.
- Local per-account archive for chats, groups and channels, themes, Russian UI,
  and a lighter adaptive launcher icon with a themed-icon layer.
- Live offline Android dictation in the editable message field (TinyASR, bundled Russian/English/Ukrainian model),
  with user-controlled recording and editable draft insertion. No speech API.
- Store and payment functions are available in Information behind safety
  confirmations. Independently review recipients, invoices and amounts:
  payments may be irreversible and refunds are not guaranteed.

The client uses upstream NYM backend APIs; it does not provide a replacement
messaging backend. Opening an external browser or app uses that app's own
network and behavior. Native FCM is not configured in this Android build.

## Development and distribution

See [build, routing, testing and release instructions](docs/BUILD.md). Keep
credentials, proxy secrets and signing keys out of the repository. Source checks
alone do not establish device performance, live network availability or security.

Original upstream documentation is retained in
[docs/upstream/NYM-README.md](docs/upstream/NYM-README.md).

## AI-assisted development

Some changes were developed with assistance from Pupe (a ChatGPT Dot by OpenAI).
Pupe has no separate GitHub contributor profile. Some historical AI-assisted
commits used incorrect Git author metadata; the unrelated GitHub profile linked
by that metadata should not be understood as the AI assistant or credited for
those changes. This clarification does not change upstream licensing or notices.
