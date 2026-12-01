import XCTest

final class HomeFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testBundledSofasAppearInLibrary() {
        let app = launch()
        let library = app.buttons["surveyHomeLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        XCTAssertTrue(app.navigationBars["Libreria arredi"].waitForExistence(timeout: 10))
        for name in ["Divano a L · Richard.Fuentes", "Divano a L · Unknown Space",
                     "Divano LOWLINE · 3 posti", "Divano NEST · 2 posti"] {
            let title = app.staticTexts[name]
            if !title.exists { app.swipeUp() }
            XCTAssertTrue(title.waitForExistence(timeout: 5), name)
        }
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
    func testReopenSavedLidarSurveyShowsOneSharedWallAndDoor() {
        let app = launch(fixture: "saved-lidar")
        let surveys = app.buttons["drawSurvey"]
        XCTAssertTrue(surveys.waitForExistence(timeout: 15))
        surveys.tap()
        let fixture = app.buttons["saveLegacyLidarFixture"]
        XCTAssertTrue(fixture.waitForExistence(timeout: 8))
        fixture.tap()
        let saved = app.descendants(matching: .any)["savedSurvey-Rilievo LiDAR salvato"].firstMatch
        let edit = app.buttons["editPlan"]
        let canvas = app.descendants(matching: .any)["surveyEditorCanvas"].firstMatch
        for attempt in 0..<2 {
            XCTAssertTrue(saved.waitForExistence(timeout: 8))
            reveal(saved, in: app)
            saved.tap()
            XCTAssertTrue(edit.waitForExistence(timeout: 8))
            reveal(edit, in: app)
            edit.tap()
            XCTAssertTrue(canvas.waitForExistence(timeout: 8))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1 pareti nascoste, 1 porte, 1 muri coincidenti"),
                                                  object: canvas)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed, "Editor: \(String(describing: canvas.value))")
            attachScreenshot(app, name: "Rilievo LiDAR salvato – \(attempt + 1)")
            if attempt == 0 {
                app.buttons["Salva"].tap()
                app.terminate()
                app.launch()
                XCTAssertTrue(surveys.waitForExistence(timeout: 15))
                surveys.tap()
            }
        }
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
        let rescan = app.buttons["rescanSelectedWall"]
        XCTAssertTrue(rescan.waitForExistence(timeout: 6))
        rescan.tap()
        XCTAssertTrue(app.navigationBars["Riscansiona parete 1"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["wallRescanUnavailable"].waitForExistence(timeout: 6))
        app.buttons["cancelWallRescan"].tap()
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
        XCTAssertTrue(app.buttons["commitScan"].waitForExistence(timeout: 8), app.debugDescription)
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
    func testInteractivePlanReplacesFurnitureAndPresentsFullScreen3D() {
        let app = XCUIApplication()
        app.launchEnvironment["REKIT_UI_SESSION"] = UUID().uuidString
        app.launchEnvironment["REKIT_UI_FIXTURE"] = "scan"
        app.launchEnvironment["REKIT_UI_FURNITURE_EDIT"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["drawSurvey"].waitForExistence(timeout: 15))
        app.buttons["drawSurvey"].tap()
        XCTAssertTrue(app.buttons["surveyScanFixture"].waitForExistence(timeout: 8))
        app.buttons["surveyScanFixture"].tap()
        XCTAssertTrue(app.buttons["commitScan"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["surveyObjectCount"].label, "3 / 3 visibili in pianta")
        attachScreenshot(app, name: "01 Rilievo simulato con arredi")
        app.buttons["commitScan"].tap()

        let render = app.buttons["surveyColoredPlan"]
        XCTAssertTrue(render.waitForExistence(timeout: 10))
        reveal(render, in: app)
        render.tap()
        XCTAssertTrue(app.staticTexts["Planimetria 3D"].waitForExistence(timeout: 8))
        let scene = app.descendants(matching: .any).matching(identifier: "surveyColoredScene").firstMatch
        XCTAssertTrue(scene.exists)
        XCTAssertGreaterThan(scene.frame.height, app.frame.height * 0.85)
        attachScreenshot(app, name: "02 Planimetria 3D iniziale")
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.49)).tap()
        let selected = app.staticTexts["selected3DFurnitureName"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(selected.label, "Divano")
        attachScreenshot(app, name: "07 Arredo selezionato al tocco in 3D")
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.59, dy: 0.52))
            .press(forDuration: 0.08, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.54)))
        scene.pinch(withScale: 1.35, velocity: 0.5)
        attachScreenshot(app, name: "03 Planimetria 3D ruotata e ingrandita")
        app.buttons["Opzioni planimetria 3D"].tap()
        let finish = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Pavimento")).firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.tap()
        XCTAssertTrue(app.buttons["floorFinish-wood"].waitForExistence(timeout: 5))
        app.buttons["floorFinish-wood"].tap()
        XCTAssertTrue(app.staticTexts["Planimetria 3D"].waitForExistence(timeout: 5))
        attachScreenshot(app, name: "04 Planimetria 3D con parquet")
        let close3D = app.buttons["closeSurveyDollhouse"]
        XCTAssertTrue(close3D.waitForExistence(timeout: 6))
        close3D.tap()
        XCTAssertTrue(close3D.waitForNonExistence(timeout: 6))

        let edit = app.buttons["editPlan"]
        reveal(edit, in: app)
        edit.tap()
        let canvas = app.descendants(matching: .any).matching(identifier: "surveyEditorCanvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 6))
        app.buttons["Arredi"].tap()
        app.buttons["surveyMultiSelect"].tap()
        tapFurniturePair(in: canvas, app: app)
        XCTAssertTrue(app.staticTexts["2 arredi"].exists, app.debugDescription)
        app.buttons["surveyReplaceFurniture"].tap()
        let sectional = app.buttons["surveyModel-Divano con penisola"]
        XCTAssertTrue(sectional.waitForExistence(timeout: 5))
        sectional.tap()
        XCTAssertTrue(app.staticTexts["Divano con penisola"].waitForExistence(timeout: 5))
        attachScreenshot(app, name: "05 Divano con penisola applicato in pianta")
        app.buttons["surveyFurnitureActions"].tap()
        app.buttons["Specchia / inverti penisola"].tap()
        app.buttons["surveyFurnitureActions"].tap()
        app.buttons["Ruota di 90°"].tap()
        app.buttons["saveSurveyPlan"].tap()
        XCTAssertTrue(render.waitForExistence(timeout: 8))
        reveal(render, in: app)
        render.tap()
        XCTAssertTrue(app.staticTexts["Planimetria 3D"].waitForExistence(timeout: 8))
        attachScreenshot(app, name: "06 Penisola specchiata e ruotata in 3D")
        app.buttons["Opzioni planimetria 3D"].tap()
        app.buttons["surveySection"].tap()
        let section = app.textFields["sectionHeightMetres"]
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        replaceValue(section, with: "1.80")
        app.buttons["Applica sezione"].tap()
        XCTAssertTrue(app.staticTexts["Planimetria 3D"].waitForExistence(timeout: 5))
        attachScreenshot(app, name: "08 Sezione a 1,80 metri")
        close3D.tap()
        XCTAssertTrue(close3D.waitForNonExistence(timeout: 6))

        let viewElevations = app.buttons["openSurveyElevations"]
        reveal(viewElevations, in: app)
        viewElevations.tap()
        let elevation = app.descendants(matching: .any).matching(identifier: "surveyElevationCanvas").firstMatch
        XCTAssertTrue(elevation.waitForExistence(timeout: 6))
        let draw = app.buttons["drawElevationProfile"]
        reveal(draw, in: app)
        draw.tap()
        app.buttons["drawPolygonProfile"].tap()
        // On wall 1 the existing door ends at x = 2.20 m. Place the glazing to its right.
        let scale = min((elevation.frame.width - 108) / 4, (elevation.frame.height - 90) / 2.7)
        let vertices = [CGVector(dx: 2.65, dy: 0.45), CGVector(dx: 3.65, dy: 0.45),
                        CGVector(dx: 3.65, dy: 1.40), CGVector(dx: 3.15, dy: 1.90), CGVector(dx: 2.65, dy: 1.65)]
        for vertex in vertices {
            elevation.coordinate(withNormalizedOffset: CGVector(
                dx: 0.5 + (vertex.dx - 2) * scale / elevation.frame.width,
                dy: 0.5 - (vertex.dy - 1.35) * scale / elevation.frame.height)).tap()
        }
        attachScreenshot(app, name: "09 Disegno con quote temporanee")
        let commit = app.buttons["commitElevationProfile"]
        reveal(commit, in: app)
        XCTAssertTrue(commit.isEnabled)
        commit.tap()
        let floor = app.buttons["elevationClearance-Pavimento"]
        XCTAssertTrue(floor.waitForExistence(timeout: 5), app.debugDescription)
        reveal(floor, in: app)
        floor.tap()
        let distance = app.textFields["elevationDistanceValue"]
        XCTAssertTrue(distance.waitForExistence(timeout: 5))
        replaceValue(distance, with: "0.70")
        app.buttons["Applica quota"].tap()
        XCTAssertTrue(distance.waitForNonExistence(timeout: 5))
        let reported = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "0.7", "0,7")
        XCTAssertTrue(app.descendants(matching: .any).matching(reported).firstMatch.exists, app.debugDescription)
        app.swipeDown()
        attachScreenshot(app, name: "10 Serramento traslato e profilo esterno")
    }

    @MainActor
    private func replaceValue(_ field: XCUIElement, with text: String) {
        let previous = (field.value as? String) ?? ""
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + text)
    }

    @MainActor
    private func tapFurniturePair(in canvas: XCUIElement, app: XCUIApplication) {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // The editor aligns the longest wall with the short side of the phone.
        let span = min(canvas.frame.width - 90, (canvas.frame.height - 90) * 4 / 3)
        let dx = 1.35 * span / 4 / canvas.frame.width
        let dy = 0.75 * span / 4 / canvas.frame.height
        for (x, y) in [(0.5 - dx, 0.5 + dy), (0.5 + dx, 0.5 - dy)] {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            if app.staticTexts["2 arredi"].exists { return }
        }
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
