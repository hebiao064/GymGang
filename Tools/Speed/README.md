# Speed check

English | [简体中文](README.zh-CN.md)

Opening the app and logging sets are the two things that must stay fast. This script measures them in the simulator, with a Release build and three years of made-up data (520 workouts, 30 templates).

```sh
python3 Tools/Speed/speed.py                    # measure the code as it is
python3 Tools/Speed/speed.py --against main     # compare with another branch and mark what got slower
```

| File | What it does |
|---|---|
| `speed.py` | Builds, fills in the data, taps through the app and prints a table with the median and the slowest run |
| `probe.m` | Loaded into the app by the script, never part of the app itself. Sends the taps and records when the picture changes and how long the main thread is busy |
| `GymGangTests/SpeedData.swift` | Makes the data. Skipped in normal test runs |

How to read it:

- A tap is timed from the finger leaving the screen to the first change in the picture. Under 100 ms feels instant.
- The number in brackets is how much work the main thread did, in millions of instructions. It does not depend on how busy the computer is, so trust it when the milliseconds look odd.
- 卡 (stuck) is the longest time the main thread was busy after the tap. A value near 1000 means something waited for the system on the main thread.
- Simulator numbers from two computers cannot be compared, and a real iPhone is usually more than twice as fast. That is why there is no pass or fail limit, only the comparison with another version on the same computer.
- Do not build or run other simulators at the same time.
