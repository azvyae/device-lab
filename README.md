# device-lab

Real iOS, iPadOS, macOS, Windows and Android to test websites on, from a Linux laptop.

| Command | What runs | Where |
| --- | --- | --- |
| `lab ios` | iPhone 17 Pro simulator, iOS 26.5, Mobile Safari | GitHub's Mac (Arm) |
| `lab ipad` | iPad Pro 11-inch simulator, iPadOS 26.5, Mobile Safari | GitHub's Mac (Arm) |
| `lab mac` | macOS 26 desktop, Safari 27 | GitHub's Mac (Intel) |
| `lab windows` | Windows 11 desktop, Edge | GitHub's Windows 11 (Arm) |
| `lab android` | Android 17 emulator, Chrome | this laptop |

Add a url to open it there: `lab ios http://localhost:5173`. A localhost url reaches the dev server on the laptop.

```mermaid
flowchart LR
  browser[Chrome on the laptop] --> lab
  lab -- "SSH through a Cloudflare quick tunnel" --> runner[GitHub machine]
  runner -- "localhost:5173" --> lab
  runner --> screen[Simulator or desktop]
```

`lab shot ios page.png` saves a picture, `lab open ios <url>` opens another page, `lab list` and `lab stop` do what they say.

## What to expect

- Mac and Windows are ready in 1 to 2 minutes.
- Android takes about 15 seconds and needs 5 GB of free memory.
- iPhone and iPad take longer: GitHub is often short on Arm Macs, and `lab` waits in line for as long as that takes. After the first boot the simulator needs a few more minutes before it is quick.
- `lab ios --image macos-26-intel` usually skips the line but is much slower.
- The connection comes back by itself when it drops.

## How access works

- The machine accepts only the key in `authorized_keys`. The tunnel address is useless without it.
- `lab` checks the machine's own key before it connects.
- Tested urls never appear in the workflow's inputs or logs.
- A session ends with `lab stop`, after 60 minutes (`--minutes`), or after 10 minutes with nobody connected.

## Set up

Needs `bun`, `gh` (signed in), `cloudflared`, `ssh` and Chrome. For your own copy: fork it, put your public key in `authorized_keys`, set `LAB_REPO`.

```sh
bun install
ln -s "$PWD/lab.ts" ~/.local/bin/lab
```

## Why not iOS 27 yet

GitHub's `xcode-27` machines have iOS 27, but its simulators overload them for 15 minutes or more ([runner-images#15609](https://github.com/actions/runner-images/issues/15609)). When that is fixed, change `macos-26` in the workflow and the device name in `remote/mac-screen.sh`.
