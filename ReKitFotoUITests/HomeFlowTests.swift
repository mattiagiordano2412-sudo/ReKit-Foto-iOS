import XCTest

final class HomeFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFreshInstallCanOpenGuidedSurveyWithoutCatalog() {
        let app = launch()
        let survey = app.buttons["drawSurvey"]
        XCTAssertTrue(survey.waitForExistence(timeout: 15))
        XCTAssertTrue(survey.isEnabled)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Cantiere locale sul telefono")).firstMatch.exists)
        attachScreenshot(app, name: "Cantiere locale")
        survey.tap()
        let guided = app.buttons["guidedSurvey"]
        XCTAssertTrue(guided.waitForExistence(timeout: 5))
        XCTAssertTrue(guided.isEnabled)
        let video = app.switches["surveyVideo"]
        XCTAssertTrue(video.exists)
        XCTAssertEqual(video.value as? String, "0")
        let switchThumb = video.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        switchThumb.tap()
        XCTAssertEqual(video.value as? String, "1")
        switchThumb.tap()
        XCTAssertEqual(video.value as? String, "0")
        attachScreenshot(app, name: "Disegna rilievo")
        guided.tap()
        XCTAssertTrue(app.buttons["Esci"].waitForExistence(timeout: 5))
        let unsupported = app.staticTexts["La fotocamera AR richiede un iPhone compatibile."]
        let start = app.buttons["startRoomRecording"]
        XCTAssertTrue(unsupported.exists || start.exists)
        app.buttons["Esci"].tap()
        XCTAssertTrue(guided.waitForExistence(timeout: 5))
    }

    @MainActor
    func testCatalogEnablesArchiveAndPhotoCommands() {
        let app = launch(withCatalog: true)
        XCTAssertTrue(app.buttons["drawSurvey"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["chooseProject"].isEnabled)
        app.buttons["chooseProject"].tap()
        XCTAssertTrue(app.staticTexts["Casa di prova"].waitForExistence(timeout: 5))
        app.buttons["Chiudi"].tap()
        app.buttons["photoArchive"].tap()
        XCTAssertTrue(app.navigationBars["Foto archiviate"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Foto di prova"].waitForExistence(timeout: 5))
        app.buttons["Seleziona tutte"].tap()
        XCTAssertTrue(app.buttons["Invia selezionate"].isEnabled)
        attachScreenshot(app, name: "Archivio foto")
        app.buttons["Chiudi"].tap()
        for name in ["takePhoto", "photoGallery", "photoFiles", "shareArchive", "saveArchive", "linkRevitFolder"] {
            let control = app.buttons[name]
            reveal(control, in: app)
            XCTAssertTrue(control.isEnabled, name)
        }
        let export = app.buttons["shareArchive"]
        reveal(export, in: app)
        export.tap()
        XCTAssertTrue(app.navigationBars["Foto da esportare"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Esporta"].isEnabled)
        app.buttons["Esporta"].tap()
        let share = app.buttons["shareArchiveFile"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        XCTAssertTrue(share.isEnabled)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", ".zip")).firstMatch.exists)
        attachScreenshot(app, name: "Condivisione ZIP")
    }

    @MainActor
    func testCatalogButtonPresentsFilesPicker() {
        let app = launch()
        let button = app.buttons["importCatalog"]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        button.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Annulla"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        attachScreenshot(app, name: "Apri catalogo")
        cancel.tap()
        XCTAssertTrue(app.buttons["drawSurvey"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["drawSurvey"].isEnabled)
    }

    @MainActor
    func testDrawSaveAndReopenAPlanWithoutCamera() {
        let app = launch()
        let survey = app.buttons["drawSurvey"]
        XCTAssertTrue(survey.waitForExistence(timeout: 15))
        survey.tap()
        let draw = app.buttons["drawRoom"]
        XCTAssertTrue(draw.waitForExistence(timeout: 5))
        draw.tap()
        XCTAssertTrue(app.textFields["sketchWidth"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["sketchWidth"].value as? String, "4")
        XCTAssertEqual(app.textFields["sketchDepth"].value as? String, "3")
        app.buttons["saveSketch"].tap()
        let area = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Superficie 12")).firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 8))
        attachScreenshot(app, name: "Pianta senza fotocamera")
        let edit = app.buttons["editPlan"]
        reveal(edit, in: app)
        edit.tap()
        let options = app.buttons["selectedWallOptions"]
        XCTAssertTrue(options.waitForExistence(timeout: 6))
        options.tap()
        XCTAssertTrue(app.navigationBars["Parete 1"].waitForExistence(timeout: 6))
        let length = app.textFields["wallOptionsLength"]
        XCTAssertTrue(length.waitForExistence(timeout: 6))
        length.tap()
        length.typeText("5")
        let apply = app.buttons["wallOptionsApply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 6))
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        app.buttons["Salva"].tap()
        let resized = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Superficie 15")).firstMatch
        XCTAssertTrue(resized.waitForExistence(timeout: 8))
        let model = app.buttons["survey3D"]
        reveal(model, in: app)
        XCTAssertTrue(model.isEnabled)
        model.tap()
        XCTAssertTrue(app.navigationBars["Modello 3D"].waitForExistence(timeout: 5))
        attachScreenshot(app, name: "Modello 3D")
        app.buttons["Chiudi"].tap()
        let add = app.buttons["addDrawingRoom"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        reveal(add, in: app)
        add.tap()
        XCTAssertTrue(app.buttons["saveSketch"].waitForExistence(timeout: 5))
        app.buttons["saveSketch"].tap()
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Superficie 27")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        attachScreenshot(app, name: "Due locali sulla pianta")
    }

    @MainActor
    func testScanReviewPersistsDetectedFurnitureAndCategorySelection() {
        let app = launch(fixture: "scan")
        let survey = app.buttons["drawSurvey"]
        XCTAssertTrue(survey.waitForExistence(timeout: 15))
        survey.tap()
        let scan = app.buttons["surveyScanFixture"]
        XCTAssertTrue(scan.waitForExistence(timeout: 6))
        scan.tap()
        XCTAssertTrue(app.navigationBars["Verifica pianta del piano"].waitForExistence(timeout: 8))
        let count = app.staticTexts["surveyObjectCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 6))
        XCTAssertEqual(count.label, "2 / 2 visibili in pianta")
        let furniture = app.switches["surveyGroup-furniture"]
        XCTAssertTrue(furniture.waitForExistence(timeout: 6))
        furniture.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertEqual(furniture.value as? String, "0")
        XCTAssertEqual(count.label, "1 / 2 visibili in pianta")
        app.buttons["commitScan"].tap()
        let close = app.buttons["closeSavedScan"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        let saved = app.buttons["savedSurvey-Piano terra"]
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        saved.tap()
        let savedCount = app.staticTexts["surveyObjectCount"]
        XCTAssertTrue(savedCount.waitForExistence(timeout: 6))
        XCTAssertEqual(savedCount.label, "1 / 2 visibili in pianta")
        attachScreenshot(app, name: "Oggetti della scansione campione")
    }

    @MainActor
    private func launch(withCatalog: Bool = false, fixture: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["REKIT_UI_SESSION"] = UUID().uuidString
        app.launchEnvironment["REKIT_UI_FIXTURE"] = withCatalog ? "catalog" : fixture
        app.launch()
        return app
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if element.isHittable { return }
        app.swipeDown()
        app.swipeDown()
        for _ in 0..<7 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Controllo non raggiungibile")
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

