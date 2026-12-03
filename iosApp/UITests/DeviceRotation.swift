import XCTest

/// Gira el simulador (iosApp/ci/demo.sh, capturas en horizontal de un iPad): `simctl` no sabe hacerlo y
/// la orientación que deja una prueba se queda puesta al terminar. No abre la app.
final class DeviceRotation: XCTestCase {
    func testLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
    }

    func testPortrait() {
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
    }
}
