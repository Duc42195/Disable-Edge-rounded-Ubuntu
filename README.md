# Disable Edge rounded corners for Ubuntu Desktop
This scriptc copy the .desktop file of Microsoft Edge to ~/.local/share/applications/, insert  --disable-features=msFeatureGroupNewLookAndFeelHoldout flag into line that start with "Exec"

run by 
```bash
chmod +x disable-edge-rounded-ubuntu.sh
./disable-edge-rounded-ubuntu.sh
```
This script log detail debug info, I am working on toggle it.