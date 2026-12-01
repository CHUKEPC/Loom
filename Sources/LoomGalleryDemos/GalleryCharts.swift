import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let charts = LoomGalleryPage(id: "charts", title: "Charts", summary: "Native Loom charts: line, area, stacked, bars, percent-to-pie zoom, step detail zoom, currency axes, range selector, tooltips", source: #"""
title "Charts"

state lineMode = "line"
state barMode = "stackedBars"
state currencyMode = "TON"
state styleMode = "glass"
state lineRange = [0.2, 1.0]
state lineVisible = ["y0", "y1", "y2"]
state dualRange = [0.0, 1.0]
state dualVisible = ["y0", "y1"]
state barRange = [0.15, 1.0]
state barVisible = ["y0", "y1", "y2"]
state pctRange = [0.0, 1.0]
state pctVisible = ["y0", "y1", "y2", "y3"]
state stepRange = [0.0, 1.0]
state stepVisible = ["y0", "y1"]
state stepZoomed = false
state stepZoomDay = 1704067200
state showSkeleton = true

state days = [
    1704067200, 1704153600, 1704240000, 1704326400, 1704412800, 1704499200,
    1704585600, 1704672000, 1704758400, 1704844800, 1704931200, 1705017600,
    1705104000, 1705190400, 1705276800, 1705363200, 1705449600, 1705536000,
    1705622400, 1705708800, 1705795200, 1705881600, 1705968000, 1706054400
]

state growthSeries = [
    ["id": "y0", "name": "Joined", "color": "#34C759", "darkColor": "#30D158", "values": [120, 138, 152, 145, 168, 195, 210, 198, 224, 248, 239, 265, 282, 274, 298, 315, 342, 330, 358, 376, 392, 410, 428, 452]],
    ["id": "y1", "name": "Left", "color": "#FF3B30", "darkColor": "#FF453A", "values": [24, 28, 31, 22, 35, 29, 41, 33, 38, 44, 36, 42, 39, 47, 45, 51, 48, 53, 49, 58, 54, 61, 57, 63]],
    ["id": "y2", "name": "Muted", "color": "#3497ED", "darkColor": "#3E88F7", "values": [55, 62, 58, 69, 73, 80, 77, 85, 92, 88, 96, 102, 99, 108, 114, 118, 125, 121, 132, 139, 135, 146, 151, 160]]
]

state dualSeries = [
    ["id": "y0", "name": "Views", "color": "#3497ED", "darkColor": "#3E88F7", "values": [1200, 1420, 1680, 1510, 1890, 2150, 2410, 2280, 2590, 2840, 2710, 3050, 3290, 3120, 3480, 3690, 3910, 3740, 4120, 4360, 4520, 4780, 4910, 5240]],
    ["id": "y1", "name": "Shares", "color": "#FF9500", "darkColor": "#FF9F0A", "values": [18, 22, 29, 24, 31, 38, 45, 41, 52, 58, 49, 63, 68, 61, 74, 82, 89, 78, 94, 102, 98, 112, 118, 129]]
]

state sourceSeries = [
    ["id": "y0", "name": "Channels", "color": "#3497ED", "darkColor": "#3E88F7", "values": [80, 95, 110, 88, 120, 135, 148, 122, 140, 165, 152, 178, 190, 164, 185, 205, 218, 194, 210, 232, 224, 248, 256, 275]],
    ["id": "y1", "name": "Search", "color": "#4BD964", "darkColor": "#30D158", "values": [42, 48, 55, 50, 61, 68, 72, 64, 70, 82, 76, 88, 94, 86, 92, 104, 110, 98, 108, 116, 112, 124, 130, 138]],
    ["id": "y2", "name": "URL", "color": "#FAC737", "darkColor": "#FFD60A", "values": [28, 32, 30, 36, 40, 45, 48, 42, 50, 54, 49, 58, 62, 55, 60, 66, 70, 64, 68, 74, 71, 78, 82, 88]]
]

state langSeries = [
    ["id": "y0", "name": "English", "color": "#3497ED", "darkColor": "#3E88F7", "values": [48, 50, 47, 52, 51, 49, 53, 52, 50, 48, 51, 54, 52, 49, 50, 53, 55, 51, 52, 54, 53, 50, 51, 52]],
    ["id": "y1", "name": "Spanish", "color": "#4BD964", "darkColor": "#30D158", "values": [22, 21, 23, 20, 21, 22, 20, 21, 22, 24, 21, 20, 21, 22, 23, 21, 19, 22, 21, 20, 21, 22, 22, 21]],
    ["id": "y2", "name": "German", "color": "#FAC737", "darkColor": "#FFD60A", "values": [18, 17, 18, 16, 17, 17, 16, 15, 16, 16, 17, 15, 16, 17, 16, 15, 15, 16, 16, 15, 15, 16, 16, 16]],
    ["id": "y3", "name": "Other", "color": "#AF52DE", "darkColor": "#BF5AF2", "values": [12, 12, 12, 12, 11, 12, 11, 12, 12, 12, 11, 11, 11, 12, 11, 11, 11, 11, 11, 11, 11, 12, 11, 11]]
]

state tonSeries = [
    ["id": "y0", "name": "TON", "color": "#3497ED", "darkColor": "#3E88F7", "values": [1200000000, 1850000000, 1420000000, 2100000000, 2650000000, 1980000000, 3150000000, 2840000000, 3420000000, 2950000000, 3780000000, 4120000000, 3650000000, 4480000000, 4920000000, 4310000000, 5180000000, 4760000000, 5420000000, 5890000000, 5120000000, 6240000000, 5980000000, 6650000000]]
]

state xtrSeries = [
    ["id": "y0", "name": "Stars", "color": "#FFAA00", "darkColor": "#FFD60A", "values": [180, 240, 210, 310, 380, 290, 450, 410, 520, 470, 590, 640, 580, 710, 760, 690, 820, 780, 890, 940, 860, 1020, 980, 1140]]
]

state hourOffsets = [0, 3600, 7200, 10800, 14400, 18000, 21600, 25200, 28800, 32400, 36000, 39600, 43200, 46800, 50400, 54000, 57600, 61200, 64800, 68400, 72000, 75600, 79200, 82800]

state stepHourSeries = [
    ["id": "y0", "name": "Views", "color": "#3497ED", "darkColor": "#3E88F7", "values": [42, 38, 30, 26, 29, 44, 78, 124, 182, 215, 240, 268, 252, 274, 298, 312, 286, 264, 245, 218, 190, 154, 112, 74]],
    ["id": "y1", "name": "Shares", "color": "#FF9500", "darkColor": "#FF9F0A", "values": [4, 3, 2, 2, 3, 5, 8, 14, 21, 26, 30, 34, 29, 32, 38, 41, 35, 31, 28, 24, 19, 14, 10, 6]]
]

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 8, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(16).fillWidth()
    }
}

component Pill(label, active) {
    Text(label).font(.caption).padding(h: 10, v: 5)
        .background(active ? .accent : .surface).color(active ? .accentText : .text).cornerRadius(8)
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        HStack(spacing: 8) {
            VStack(spacing: 4, alignment: .leading) {
                Text("Charts").font(.largeTitle)
                Text("Native Loom-drawn charts: hover for tooltips, drag preview handles, click legend chips to toggle or long-press to solo").color(.secondary)
            }.grow()
            Pill(label: "Glass", active: styleMode == "glass").onTap { styleMode = "glass" }
            Pill(label: "Classic", active: styleMode == "classic").onTap { styleMode = "classic" }
        }

        Demo(title: "Line, Area & Stacked Area", note: "Switch modes, drag range handles, toggle series in the legend") {
            HStack(spacing: 6) {
                Pill(label: "Line", active: lineMode == "line").onTap { lineMode = "line" }
                Pill(label: "Area", active: lineMode == "area").onTap { lineMode = "area" }
                Pill(label: "Stacked Area", active: lineMode == "stackedArea").onTap { lineMode = "stackedArea" }
            }
            Chart(type: lineMode, series: growthSeries, x: days, range: $lineRange, visible: $lineVisible, style: styleMode).id("demo.line")
            ChartPreview(type: lineMode, series: growthSeries, x: days, range: $lineRange, visible: $lineVisible, style: styleMode)
            ChartLegend(series: growthSeries, visible: $lineVisible, style: styleMode)
        }

        Demo(title: "Dual Y-Axis", note: "Independent left and right Y scales colored by series with aligned horizontal gridlines") {
            Chart(type: .line, series: dualSeries, x: days, range: $dualRange, visible: $dualVisible, dualAxis: true, style: styleMode).id("demo.dual")
            ChartPreview(type: .line, series: dualSeries, x: days, range: $dualRange, visible: $dualVisible, dualAxis: true, style: styleMode)
            ChartLegend(series: dualSeries, visible: $dualVisible, style: styleMode)
        }

        Demo(title: "Stacked & Grouped Bars", note: "Hover dims non-hovered columns; stacked tooltip includes Total row") {
            HStack(spacing: 6) {
                Pill(label: "Stacked Bars", active: barMode == "stackedBars").onTap { barMode = "stackedBars" }
                Pill(label: "Grouped Bars", active: barMode == "bars").onTap { barMode = "bars" }
            }
            Chart(type: barMode, series: sourceSeries, x: days, range: $barRange, visible: $barVisible, style: styleMode).id("demo.bars")
            ChartPreview(type: barMode, series: sourceSeries, x: days, range: $barRange, visible: $barVisible, style: styleMode)
            ChartLegend(series: sourceSeries, visible: $barVisible, style: styleMode)
        }

        Demo(title: "Currency Axes (TON & Stars)", note: "Left axis formats TON or XTR with vector glyphs; right axis shows USD conversion") {
            HStack(spacing: 6) {
                Pill(label: "TON", active: currencyMode == "TON").onTap { currencyMode = "TON" }
                Pill(label: "Stars (XTR)", active: currencyMode == "XTR").onTap { currencyMode = "XTR" }
            }
            Chart(type: .stackedBars, series: currencyMode == "TON" ? tonSeries : xtrSeries, x: days, currency: currencyMode, rate: currencyMode == "TON" ? 5.25 : 0.013, style: styleMode).id("demo.currency")
            ChartPreview(type: .stackedBars, series: currencyMode == "TON" ? tonSeries : xtrSeries, x: days, style: styleMode)
        }

        Demo(title: "Percent Area with Built-In Pie Zoom", note: "Click any day to zoom client-side into a 7-day Pie chart, then click Zoom Out") {
            Chart(type: .percent, series: langSeries, x: days, range: $pctRange, visible: $pctVisible, zoomToPie: true, style: styleMode).id("demo.percent")
            ChartPreview(type: .percent, series: langSeries, x: days, range: $pctRange, visible: $pctVisible, style: styleMode)
            ChartLegend(series: langSeries, visible: $pctVisible, style: styleMode)
        }

        Demo(title: "Step Chart with Async Detail Zoom", note: "Click a day to drill into hourly detail via .onZoom, then click Zoom Out") {
            let activeX = stepZoomed ? map(hourOffsets, o => stepZoomDay + o) : days
            let activeSeries = stepZoomed ? stepHourSeries : dualSeries
            Chart(type: .step, series: activeSeries, x: activeX, range: $stepRange, visible: $stepVisible, dualAxis: true, xFormat: stepZoomed ? .hour : .day, zoomable: !stepZoomed, zoomed: stepZoomed, style: styleMode)
                .onZoom { stepZoomDay = x; stepZoomed = true; stepRange = [0.0, 1.0] }
                .onZoomOut { stepZoomed = false; stepRange = [0.0, 1.0] }
                .id("demo.step")
            if !stepZoomed {
                ChartPreview(type: .step, series: dualSeries, x: days, range: $stepRange, visible: $stepVisible, dualAxis: true, style: styleMode)
            }
            ChartLegend(series: activeSeries, visible: $stepVisible, style: styleMode)
        }

        Demo(title: "Standalone Pie", note: "Proportional slices with inline percentages and radial hover pop-out") {
            Chart(type: .pie, series: langSeries, x: days, visible: $pctVisible, style: styleMode).id("demo.pie")
        }

        Demo(title: "Skeleton & Error States", note: "Pure Core Animation shimmer skeleton and error placeholder") {
            HStack(spacing: 6) {
                Pill(label: "Skeleton", active: showSkeleton).onTap { showSkeleton = true }
                Pill(label: "Error", active: !showSkeleton).onTap { showSkeleton = false }
            }
            Chart(type: .line, series: [], x: [], loading: showSkeleton, skeletonSeries: 3, error: showSkeleton ? "" : "Statistics for this period are not available yet.", style: styleMode).id("demo.state")
        }
    }.padding(24)
}.background(.background).fillHeight()
"""#)
}
