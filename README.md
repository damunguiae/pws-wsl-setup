# pws-wsl-setup
===
Script to create an WSL instance in windows and choose the disk where is going to be installed


## How to use
===
Save the script below as Install-Ubuntu2404-WSL.ps1.

Open PowerShell as Administrator.

Example (auto-download + custom location on D:):
```
.\Install-Ubuntu2404-WSL.ps1 -InstallPath 'D:\WSL\Ubuntu2404'
```
Example (use a local rootfs tarball you already have):
```
.\Install-Ubuntu2404-WSL.ps1 -InstallPath 'D:\WSL\Ubuntu2404' -RootFsPath 'C:\Users\you\Downloads\ubuntu-24.04-rootfs.tar.xz'
```
Optional: create a non-root user during setup:
```
.\Install-Ubuntu2404-WSL.ps1 -InstallPath 'D:\WSL\Ubuntu2404' -DefaultUser 'david'
```
