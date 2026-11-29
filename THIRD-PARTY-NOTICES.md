# Third-party notices

King Kong Mixer includes code adapted from the following projects.

## FineTune

https://github.com/ronitsingh10/FineTune

Copyright (C) 2026 Ronit Singh

Licensed under the GNU General Public License v3.0. The full license text is in [LICENSE](LICENSE).

Adapted parts:
- `Sources/AudioApps.swift`: the list of hidden system processes, and grouping helper processes under their app
- `Sources/AppVolumeTap.swift`: `disableHardwareInputStreams()`, Bluetooth drift-compensation handling, and the gain-ramp formula

## AudioCap

https://github.com/insidegui/AudioCap

Adapted parts:
- `Sources/CoreAudioUtils.swift`: `AudioCapturePermission` (System Audio Recording permission check)
- `Sources/AppVolumeTap.swift`: process tap and aggregate device setup

```
Copyright (c) 2024 Guilherme Rambo

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

- Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer. 

- Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```
