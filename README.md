# Sumo for iPhone

Sumo's iPhone browser, built on Brave's iOS source. Sumo's changes are patches and an overlay on a Brave tag, as in Sumo for Android.

| Path | What |
| --- | --- |
| `ios/patches/`, `ios/removed.txt` | Sumo's patches on Brave's source, and the files taken out |
| `ios/overlay/` | whole files copied over it: the assistant, SumoLink, icons and pictures |
| `ios/names.py`, `ios/texts.py` | the name pass on Brave's code and its translations |
| `ios/source.py` | puts the changes on a clean checkout of Brave's tag, and writes them back |
| `scripts/build-sumo-ios.sh` | run from Linux: the checkout, the build and its state on the Mac |
| `scripts/mac/` | what runs there: the source, the app for the simulator, the release |
| `tests/` | the tests of the assistant and the app |

The build reads the shared parts from [SumoBrowser](https://github.com/amplifiedarchitect/SumoBrowser): SumoLink (`packages/link`)
and Shields' lists.

License: [MPL 2.0](LICENSE), the same as Brave's iOS source.
