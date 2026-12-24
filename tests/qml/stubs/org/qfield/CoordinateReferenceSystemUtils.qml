pragma Singleton
import QtQuick
QtObject {
    function wgs84Crs() { return { authid: "EPSG:4326", isGeographic: true } }
    function fromDescription(d) { return { authid: d, isGeographic: d === "EPSG:4326" } }
}
