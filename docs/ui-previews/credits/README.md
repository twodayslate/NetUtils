# Shared credit previews

Native iOS 27.3 simulator captures from the credit UI tests. This simulator has no iCloud account, so the screenshots show an unavailable balance and disabled hosted lookup and purchase actions.

The query control places the URL above its credit indicator and send button in one glass surface. Only the query cost is shown beside the indicator; tapping it opens the detailed credit summary with a native zoom transition. Tool card headers contain no credit amounts.

The ring is green when two lookups at the displayed cost are affordable, yellow when only the current lookup is affordable, and red when the current lookup is unaffordable. A zero paid balance uses `exclamationmark.triangle.fill`; an unavailable paid balance uses a neutral dashed ring.

| Query control | Credit summary |
| --- | --- |
| ![Query cost inside the glass URL control](query-bar.png) | ![Credit summary opened from the query indicator](lookup-summary.png) |

Settings uses inset grouped styling, with Credits first and a direct Balance & Plans link. Data Feeds retains provider usage and personal API key settings.

![Inset grouped Settings with Credits first](settings.png)
