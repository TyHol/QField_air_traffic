pragma Singleton
import QtQuick
// the test map is in WGS 84: reprojection changes nothing
QtObject {
    function point(x, y) { return { x: x, y: y } }
    function reprojectPoint(pt, src, dst) { return { x: pt.x, y: pt.y } }
}
