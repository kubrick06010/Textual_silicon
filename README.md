# Textual Silicon [![GitHub release](https://img.shields.io/github/v/release/kubrick06010/Textual_silicon?include_prereleases)](https://github.com/kubrick06010/Textual_silicon/releases) ![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg)

> [!IMPORTANT]
> This is an independent community project. It is not affiliated with, endorsed by, or supported by Codeux Software, LLC.

Textual is a highly customizable app for interacting with Internet Relay Chat (IRC) chatrooms on macOS.

Textual Silicon targets Apple Silicon (`arm64`) on macOS 12+ and includes modern IRCv3 support (`CAP LS 302`, `message-tags`, `msgid`, `batch`, `labeled-response`, `standard-replies`, `SASL SCRAM-SHA-256`, `sts`, `account-tag`/`account-notify`/`extended-join`/`invite-notify`/`setname`/`bot`/`extended-monitor`, `draft/chathistory`, `draft/read-marker`, `draft/multiline`, `draft/metadata-2` profiles and avatars, `draft/message-redaction`, `draft/channel-rename`, `draft/account-registration`, `draft/pre-away`, `+draft/channel-context`, `UTF8ONLY`, and native UI for `+reply` and `+draft/react`).

Textual can be customized with styles written in CSS, HTML, and JavaScript; plugins written in Objective-C and Swift; and scripts written in AppleScript and other languages.

## Automated builds

GitHub Actions builds the app for Apple silicon on every pull request and push
to `master`. Pushing a tag whose name starts with `v` (for example, `v7.2.7-1`)
also creates a GitHub prerelease containing the app, generated release notes,
and its SHA-256 checksum. Re-running the workflow safely replaces the assets
of the same release instead of creating a duplicate.

Maintainers publish a version from an up-to-date `master` with an annotated
tag:

```sh
git tag -a v7.2.7-1 -m "Textual Silicon v7.2.7-1"
git push origin v7.2.7-1
```

The tag push is the publication trigger. Do not reuse or move a published tag;
create a new version tag for a replacement build.

The automated artifact is currently ad hoc signed but not notarized. It is
published as a prerelease until the project uses its own Developer ID identity,
notarization, bundle identifiers, and production entitlements. macOS may still
block a downloaded ad hoc build because of the quarantine attribute; follow the
installation note in the user guide if that happens.

## Resources

- [Repository](https://github.com/kubrick06010/Textual_silicon)
- [Documentation](https://kubrick06010.github.io/Textual_silicon/)
- [Issues and support](https://github.com/kubrick06010/Textual_silicon/issues)
- \#textual on irc.libera.chat

## Note Regarding Downloading Source Code

Textual is dependent on several other projects to build. This repository is automatically linked against these other projects using what are known as "submodules" — Clicking the "Download ZIP" button to build a copy of Textual will not download a copy of these projects. The source code must be cloned using [Github for Mac](https://mac.github.com/) or by using the following commands in Terminal:

```
git clone https://github.com/kubrick06010/Textual_silicon.git
cd Textual_silicon
git submodule update --init --recursive
```

## Note Regarding Code Signing

**DO NOT change the Code Signing Identity setting through Xcode.** Textual uses a configuration file to specify the code signing identity. This allows it to be used across all projects associated with Textual without having to modify each.

**DO** edit the file located at [Configurations/Build/Code Signing Identity.xcconfig](Configurations/Build/Code%20Signing%20Identity.xcconfig).

**It is HIGHLY DISCOURAGED to turn off code signing.** Certain features rely on the fact that Textual is properly signed and is within a sandboxed environment.

**TEXTUAL DOES NOT REQUIRE A CERTIFICATE ISSUED BY APPLE TO BUILD** which means there is absolutely no reason to turn code signing off.

## Note Regarding Trial Mode

The code which is responsible for licensing paid copies of Textual is in the source code that you download from here.

If you do not have a license key, then set the ``TEXTUAL_BUILT_WITH_LICENSE_MANAGER`` flag to `0` in the `Standard Release` configuration file to disable the inclusion of this code at build time.

## Building Textual

Textual Silicon targets Apple Silicon (`arm64`) and macOS 12 or newer, and builds with Xcode (Swift 5). Local builds default to ad hoc signing in [Configurations/Build/Code Signing Identity.xcconfig](Configurations/Build/Code%20Signing%20Identity.xcconfig).

**DO NOT change the Code Signing Identity setting through Xcode.** Modify [Configurations/Build/Code Signing Identity.xcconfig](Configurations/Build/Code%20Signing%20Identity.xcconfig) instead.

For a local Debug build and launch, run `./script/build_and_run.sh`. For release builds, use the `Textual (Standard Release)` build scheme.

## Original Limechat License

Textual began as a fork of [LimeChat](https://github.com/psychs/limechat) in 2010

LimeChat's original license is presented below.

<pre>
The New BSD License

Copyright (c) 2008 - 2010 Satoshi Nakagawa < psychs AT limechat DOT net >
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
SUCH DAMAGE.
</pre>

## License for content originating from Textual

Unless stated otherwise by Textual's [Acknowledgements.pdf](Acknowledgements.pdf) document, the license presented below shall govern the distribution of and modifications to; the work hosted by this repository.

<pre>
Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
      Please see Acknowledgements.pdf for additional information.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

   * Redistributions of source code must retain the above copyright
     notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above copyright
     notice, this list of conditions and the following disclaimer in the
     documentation and/or other materials provided with the distribution.
   * Neither the name of Textual, "Codeux Software, LLC", nor the
     names of its contributors may be used to endorse or promote products
     derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
SUCH DAMAGE.
</pre>
