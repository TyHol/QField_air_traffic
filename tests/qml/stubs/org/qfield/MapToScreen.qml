import QtQuick
// map point -> screen point, following the map as it moves (as QField's MapToScreen)
QtObject {
    property var mapSettings
    property var mapPoint
    readonly property point screenPoint: (mapSettings && mapPoint) ? mapSettings.coordinateToScreen(mapPoint)
                                                                   : Qt.point(0, 0)
}
