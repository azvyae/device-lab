# device-lab

Real iOS, iPadOS, macOS, Windows and Android to test websites on, from a Linux laptop.

| Command | What runs | Where |
| --- | --- | --- |
| `lab ios` | iPhone 18 Pro simulator, Mobile Safari | GitHub's Mac |
| `lab ipad` | iPad Pro 11-inch simulator, Mobile Safari | GitHub's Mac |
| `lab mac` | macOS desktop, Safari | GitHub's Mac |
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
