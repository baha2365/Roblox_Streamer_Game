# Streamer Game

A Roblox game about the life of a streamer: start with a small house and a small PC, then upgrade.

## What is in here

| Folder | Where it is in Studio | What it holds |
| --- | --- | --- |
| `src/Shared` | `ReplicatedStorage.Shared` | Code shared by server and players, including the house rules |
| `src/Server` | `ServerScriptService.Server` | Server code |
| `src/Client` | `StarterPlayer.StarterPlayerScripts.Client` | Player code: camera, movement, build mode |
| `place` | The whole place | A full copy: map, furniture, buttons and scripts |

## Saving progress

1. In Studio, press **Ctrl+S**. Script Sync keeps `src` up to date by itself once it is set up.
2. If the map, furniture or UI changed, use **File > Download a Copy** in Studio and save over `place/StreamerGame.rbxl`.
3. In VS Code, open **Source Control**, type a message, press **Commit**, then **Sync Changes**.

Script Sync only covers scripts, so step 2 is what puts map changes on GitHub.

## Setting up Script Sync (once per PC)

For each of the three `src` folders: right-click the matching item in Studio's Explorer, choose
**Script Sync > Sync with Directory**, and pick the folder. If Studio asks which version to keep, choose **Keep Studio**.
