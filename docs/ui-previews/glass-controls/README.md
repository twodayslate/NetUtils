# Glass controls previews

Simulator captures from iOS 27.3. Saved lookup examples use `example.com`, Ping uses loopback, and View Source loads a local HTML fixture.

Host lookup and saved results share an interactive glass capsule with accent actions. Saved URLs use secondary text and open copy actions when tapped; Time Machine remains a separate action. Connectivity uses a green or hollow glass dot and stays inside the available safe area on Duo.

## Ping

![Ping before and after](ping-before-after.jpg)

## Saved URL copy actions

![Saved URL before and after](saved-url-before-after.jpg)

## View Source

The URL stays at the bottom of one persistent glass panel. The panel starts at 75% of the available height and snaps to 88 pt, 50%, 75%, or full height. Dragging follows the finger; releasing settles with a spring. Reduce Motion uses a short ease-out transition.

| Light | Dark |
| --- | --- |
| ![View Source in light mode](source-light.png) | ![View Source in dark mode](source-dark.png) |

The recording below shows tapping to collapse and expand, followed by dragging to full height and back down.

![View Source panel movement](source-motion.gif)
