# Store random shi
Just a repository for me to store the things I’ll need.

## Backup and restore drivers
Create path for restore:
```cmd
md D:\DriverBackup
```
Backup:
```cmd
dism /online /export-driver /destination:D:\DriverBackup
```
Restore:
```cmd
pnputil /add-driver "D:\DriverBackup\*.inf" /subdirs /install /reboot
```

## Useful Repos, links and yk hehe (Last updated Dec 9 2026)

### Windows optimization, NVIDIA driver & yk hehe 

- [Winutil](https://winutil.christitus.com/) - Open Source Windows Setup Utility

  **Stable Branch (recommended), run in Powershell (Admin)**
  ```ps1
  irm https://christitus.com/win | iex
  ```
- [Microslop nightmare](https://github.com/massgravel/Microsoft-Activation-Scripts) — Windows and Office download and something else

- [581.42](https://www.nvidia.com/en-us/drivers/details/257133/) — recommended driver for NVIDIA 4000 series gpu and below

### Automatic app installation
- [Ninite](https://ninite.com/.net10-.net4.8.1-.net8-.net9-.netx10-.netx8-.netx9-7zip-aspnet10-aspnet8-aspnet9-aspnetx10-aspnetx8-aspnetx9-brave-chrome-discord-everything-git-githubdesktop-klitecodecs-node.js26-revo-steam-vcredist05-vcredist08-vcredist10-vcredist12-vcredist13-vcredist15-vcredistx05-vcredistx08-vcredistx10-vcredistx12-vcredistx13-vcredistx15-vscode-winrar/) run .exe file to install automatically

- [Winutil config](<./Winutil/Apps Winutil.json>) select gear icon at top right -> Import then select .json

### Software 
- [HyperLis](https://github.com/ZitTechLab/HyperLis) - A Software for IT Support
- [MSI CrystalDewWorld](https://jp.msi.com/Landing/mihoshimei/nb#crystaldewworld) — Anime asf CrystalDisk
- [SpotX](https://github.com/SpotX-Official/SpotX) — The green app for listening
- [Vencord](https://github.com/Vendicated/Vencord) - The "cutest" Discord client mod
- [Aegisub](https://aegisub.org/) - Creating and modifying subtitles
- [ElysiaJS](https://elysiajs.com/) — Elysia Backend TypeScript framework
- [SSMS](https://learn.microsoft.com/en-us/ssms/release-history) or [SSMS](https://learn.microsoft.com/en-us/ssms/install/install?view=sql-server-ver16) — Microslop SSMS links
- [SQL Express 22](https://learn.microsoft.com/en-us/answers/questions/5620889/where-can-i-download-sql-server-2022-express-for-o) - SQL 22 download
- [TB Adguard](https://files.rg-adguard.net/category) - Windows & Office download links
- [surrealra1n](https://github.com/pwnerblu/surrealra1n) — IOS Tethered downgrade tool for macOS/Linux
- [WSA Next](https://github.com/wesmar/wsa-next) - Run discontinued Windows Subsystem for Android (kinda like emlators but better)
- [Mister Download Manager](https://github.com/anefzaoui/misterdownloadmanager) - Free open-source download manager

### Utilities
- [Custom Resolution Utility](https://customresolutionutility.net) - Monitor resolution editor 
- [GoodbyeDPI](https://github.com/ValdikSS/GoodbyeDPI) — Unblock steam for Vietnamese users
- [IDuMa Reset](https://github.com/J2TEAM/idm-trial-reset) - Use IDuMa longer *(thanks J2team)*
- [Ventoy](https://github.com/ventoy/Ventoy) - Create bootable ISO
- 
### Online Tools
- [OpenMouse](https://control.openmouse.app/) — Open Mouse driver for all gaming mice
- [SuperPaste](https://superpaste.app/) — Paste and download text or files quickly
- [ray.so](https://ray.so/) — Create images of code snippets
- [Font Awesome](https://fontawesome.com/) — Popular icon library and toolkit
- [shots.so](https://shots.so/) - Create mockup for screenshots
- [Audioalter](https://audioalter.com/) — Audioalter online audio toolkit
- [MVSEP](https://mvsep.com/en/home?sep_type=48&add_opt1=9) — MVSEP Music & Voice Separation for free
- [WKD](https://wkd.gg/) - Minecraft seed explorer and some other tools
- [Web.dev](https://web.dev/) - Learn website development

### OBS, Video & Editing
- [yt-chat-fetcher](https://github.com/AppleSang/yt-chat-fetcher) — OBS YT Chat Fetcher by AppleSang
- [irl-switcher](https://github.com/AppleSang/irl-switcher) — Auto-switch OBS scene when IRL stream drops via WebSocket
- [VDO Ninja](https://vdo.ninja/) — OBS VDO Ninja
- [Septapus Chat v2](https://chatv2.septapus.com/) — OBS CSS Chat generator v2
- Some free Abode MOGRTs and assets:
  - [Mixkit](https://mixkit.co/free-premiere-pro-templates/mogrt/)
  - [Mixkit 2](https://mixkit.co/free-premiere-pro-templates/text/)
  - [Enchanted Media](https://www.enchanted.media/downloads/category/premiere-pro-templates/free-premiere-pro-templates/)
  - [Mister Horse](https://misterhorse.com/) - Plugin for Abode
- [Myinstants](https://www.myinstants.com/en/instant/cat-laugh-meme-1-15761/) - Sound effects for editing

### goofy
- [Panzoid](https://panzoid.com/tools/gen2/clipmaker?c=538179) — goofy ahh intro maker
- Some old minecraft intros:
  - [intro](https://www.mediafire.com/file/zq7dji3ig68p95c/intro.rar/file)
  - [Intro Template Ghast Boy By WhiterrAka...](https://www.mediafire.com/file/11zrjawb92kkk05/Intro_Template_Ghast_Boy_By_WhiterrAkai_%2528Nh%25E1%25BB%259B_%25C4%2591%25E1%25BB%2583_ngu%25E1%25BB%2593n%2529.rar/file)

### Misc
- [Tedi Shop](https://tedishop.vn/) — Offline games shop for Vietnamese
- [quite a playlist](https://quiteaplaylist.com/) — Youtube Find deleted video in playlist
- [agube.lu](https://agube.lu/generator/) — osu! Health bar generator
- [osu-font-converter-js](https://vismga.github.io/osu-font-converter-js/) — Font converter for osu! skins

### Antigravity & agent skills
*I haven't used Claude Code and Codex yet so this may not work*

- [Antigravity desktop use](https://github.com/shayann07/antigravity-computer-use) - let Antigravity control your desktop 
- [System prompt for anti sycophancy and hallucination](<./AI Stuff/>)
- *trying some new skills to put them here*

[![muhehehe](./Misc/random-girl.png)](https://www.youtube.com/watch?v=ZJBQnT4rdxk)
