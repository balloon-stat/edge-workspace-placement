# edge-workspace-placement

Opens two Microsoft Edge workspaces and places each one on its assigned display.

edge-workspace-placement is a PowerShell script for dual-display Windows setups. Run the shortcut, and it opens the configured Edge workspaces if needed, then moves each workspace window to its assigned display.

> **Status:** early development. The script messages are currently in Japanese.

## How it works

- On first run, the script lists the existing Edge workspaces and asks which one goes on display 1 and which on display 2. The choice is saved in `config.json` next to the script; later runs use it directly without asking.
- If a workspace window is already open, the script moves that window. If it is closed, the script opens it first.
- Maximized windows are maximized again on the target display. Other windows keep their size and are moved inside the target display.
- Display numbers are the numbers shown in Windows display settings.
- A window is moved only after its workspace name has been identified and has remained stable, so a restored window is not moved by mistake.

## Requirements

- Windows with two displays
- Microsoft Edge with two workspaces
- Windows PowerShell 5.1 (included with Windows)

## Setup

1. Put the folder somewhere it will not be moved or deleted.
2. Run `Create-Shortcut.bat`. This creates a desktop shortcut named 「Edgeワークスペース配置」.
3. Run the shortcut. On first run, choose the workspace for each display from the list of existing workspaces.

To choose again, delete `config.json` next to the script and run the shortcut. If a configured workspace no longer exists, the selection dialog is shown again.

If you move the folder later, run `Create-Shortcut.bat` again so the shortcut points to the new location.

## Notes

- The script resolves workspace names to IDs by reading the Edge profile's `Sync Data\LevelDB`, and opens workspaces with Edge's `--launch-workspace` option. Neither is a public, documented interface, so an Edge update could change the behavior.
- When Edge is fully closed, `--launch-workspace` restores the previous workspace and ignores the specified one. The script therefore starts Edge normally first, waits for the restored window, and only then opens any missing workspace.
- The script writes `Placement-Log.txt` next to itself. The log contains workspace names and window states, but no tab titles or URLs.
- If a workspace cannot be found, run `Diagnose.bat`. It writes `Diagnose-Result.txt` and opens it in Notepad.

## License

MIT License. See [LICENSE](LICENSE).

Developed with Muse.

## 日本語

edge-workspace-placementは、Microsoft Edgeの2つのワークスペースを開き、それぞれ決められたディスプレイへ配置するPowerShellスクリプトです。

フォルダーを移動しない場所へ置き、`Create-Shortcut.bat` でデスクトップにショートカットを作って実行してください。初回実行時に、存在するワークスペースの一覧から各ディスプレイに配置するものを選びます。選択は同じフォルダーの `config.json` に保存され、次回からはそのまま起動します。選び直す場合は `config.json` を削除してください。

ワークスペースが閉じていれば開き、開いていればそのウィンドウを移動します。最大化されているウィンドウは移動先でも最大化し、それ以外は大きさを保って移動先のディスプレイ内へ収めます。
