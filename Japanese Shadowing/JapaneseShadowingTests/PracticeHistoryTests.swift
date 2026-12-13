import CoreData
import Foundation
import Testing

@testable import Japanese_Shadowing

@MainActor
struct PracticeHistoryTests {
    private func makeDefaults() throws -> (suite: String, defaults: UserDefaults) {
        let suite = "KoeLoopHistory-\(UUID())"
        return (suite, try #require(UserDefaults(suiteName: suite)))
    }

    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("KoeLoopHistory-\(UUID())", isDirectory: true)
            .appendingPathComponent("progress.sqlite")
    }

    private func makeHistory(
        storeURL: URL?,
        suite: String,
        readOnly: Bool = false
    ) -> PracticeHistoryStore {
        PracticeHistoryStore(
            persistence: CoreDataPracticeHistoryPersistence(
                storeURL: storeURL,
                legacySuiteName: suite,
                readOnly: readOnly
            )
        )
    }

    private func completion(
        id: UUID = UUID(),
        time: TimeInterval = 100,
        dialogueID: String = "dialogue-1"
    ) -> PracticeCompletion {
        PracticeCompletion(
            id: id,
            lessonID: 7,
            lessonNo: 8,
            dialogueExternalID: dialogueID,
            completedAt: Date(timeIntervalSinceReferenceDate: time),
            lessonTitle: "会話",
            dialogueNo: 1,
            dialogueTitle: "会話 1",
            durationSeconds: 12
        )
    }

    @Test func delayedFailedPreparationWaiterCannotClearTheRetryTask() async {
        let taskSlotGate = PreparationWaitGate()
        var slot = PreparationTaskSlot()
        let firstTask = Task<Void, Error> { throw PracticeHistoryTestFailure.read }
        let firstID = slot.install(firstTask)

        let fastWaiter = Task { @MainActor in
            do { try await firstTask.value } catch { slot.clear(ifCurrent: firstID) }
        }
        let delayedWaiter = Task { @MainActor in
            do { try await firstTask.value } catch {}
            await taskSlotGate.hold()
            slot.clear(ifCurrent: firstID)
        }
        await taskSlotGate.waitUntilHeld()
        await fastWaiter.value
        #expect(slot.current?.id == nil)

        let retryTask = Task<Void, Error> { await Task.yield() }
        let retryID = slot.install(retryTask)
        await taskSlotGate.release()
        await delayedWaiter.value

        #expect(slot.current?.id == retryID)
        try? await retryTask.value
    }

    private func attribute(_ name: String, type: NSAttributeType) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = false
        return attribute
    }

    @Test func initializationPublishesLoadingThenDurableHistory() async {
        let item = completion()
        let persistence = SuspendedPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)

        #expect(history.status == .idle)
        let load = Task { await history.load() }
        await persistence.waitUntilLoadStarts()
        #expect(history.status == .loading)
        #expect(history.completions.isEmpty)

        await persistence.resumeLoad(completions: [item])
        await load.value
        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
    }

    @Test func overlappingRefreshCancellationKeepsLoadingOnlyWhileOlderLoadIsActive() async {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let initialLoad = Task { await history.load() }
        guard case .load(let initialID) = await persistence.nextRequest() else {
            Issue.record("Expected the initial load")
            return
        }

        let retry = Task { await history.retryLoading() }
        guard case .load(let retryID) = await persistence.nextRequest() else {
            Issue.record("Expected the overlapping retry")
            return
        }
        #expect(history.status == .loading)

        retry.cancel()
        await retry.value
        #expect(history.status == .loading)

        let item = completion()
        await persistence.succeedLoad(initialID, revision: 1, completions: [item])
        await initialLoad.value
        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
        await persistence.failLoad(retryID, with: CancellationError())
    }

    @Test func olderLoadCanPublishAfterNewerRefreshIsCancelled() async {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let oldLoad = Task { await history.load() }
        guard case .load(let oldID) = await persistence.nextRequest() else {
            Issue.record("Expected the initial load")
            return
        }
        let newerLoad = Task { await history.retryLoading() }
        guard case .load(let newerID) = await persistence.nextRequest() else {
            Issue.record("Expected the newer retry")
            return
        }

        newerLoad.cancel()
        await newerLoad.value
        let item = completion()
        await persistence.succeedLoad(oldID, revision: 1, completions: [item])
        await oldLoad.value

        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
        await persistence.failLoad(newerID, with: CancellationError())
    }

    @Test func cancelledSaveDoesNotReplaceAnActiveInitialLoad() async {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let initialLoad = Task { await history.load() }
        guard case .load(let loadID) = await persistence.nextRequest() else {
            Issue.record("Expected the initial load")
            return
        }
        let save = Task { try await history.record(completion()) }
        guard case .record(let recordID, _) = await persistence.nextRequest() else {
            Issue.record("Expected the save")
            return
        }

        save.cancel()
        await #expect(throws: CancellationError.self) { try await save.value }
        #expect(history.status == .loading)

        await persistence.succeedLoad(loadID)
        await initialLoad.value
        #expect(history.status == .ready)
        #expect(history.completions.isEmpty)
        await persistence.failRecord(recordID, with: CancellationError())
    }

    @Test func successfulSaveRemainsVisibleWhenOverlappingRefreshIsCancelled() async throws {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let initialLoad = Task { await history.load() }
        guard case .load(let initialID) = await persistence.nextRequest() else {
            Issue.record("Expected the initial load")
            return
        }
        await persistence.succeedLoad(initialID)
        await initialLoad.value

        let refresh = Task { await history.retryLoading() }
        guard case .load(let refreshID) = await persistence.nextRequest() else {
            Issue.record("Expected refresh")
            return
        }
        let item = completion()
        let save = Task { try await history.record(item) }
        guard case .record(let recordID, let requested) = await persistence.nextRequest() else {
            Issue.record("Expected save")
            return
        }
        #expect(requested.id == item.id)

        refresh.cancel()
        await refresh.value
        await persistence.succeedRecord(recordID, revision: 2, completions: [item])
        try await save.value

        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
        await persistence.failLoad(refreshID, with: CancellationError())
    }

    @Test func overlappingRetriesCannotPublishStaleSnapshotOrLeaveLoading() async {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let initialLoad = Task { await history.load() }
        guard case .load(let initialID) = await persistence.nextRequest() else {
            Issue.record("Expected initial load")
            return
        }
        await persistence.succeedLoad(initialID)
        await initialLoad.value

        let olderRetry = Task { await history.retryLoading() }
        guard case .load(let olderID) = await persistence.nextRequest() else {
            Issue.record("Expected older retry")
            return
        }
        let newerRetry = Task { await history.retryLoading() }
        guard case .load(let newerID) = await persistence.nextRequest() else {
            Issue.record("Expected newer retry")
            return
        }
        let newerItem = completion(time: 200, dialogueID: "newer")
        await persistence.succeedLoad(newerID, revision: 20, completions: [newerItem])
        await newerRetry.value
        let olderItem = completion(time: 100, dialogueID: "older")
        await persistence.succeedLoad(olderID, revision: 10, completions: [olderItem])
        await olderRetry.value

        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [newerItem.id])
    }

    @Test func cancellingRetryPreservesTheCurrentStorageFailure() async {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let initialLoad = Task { await history.load() }
        guard case .load(let initialID) = await persistence.nextRequest() else {
            Issue.record("Expected initial load")
            return
        }
        await persistence.failLoad(initialID)
        await initialLoad.value
        #expect(history.status == .unavailable)

        let retry = Task { await history.retryLoading() }
        guard case .load = await persistence.nextRequest() else {
            Issue.record("Expected retry")
            return
        }
        retry.cancel()
        await retry.value

        #expect(history.status == .unavailable)
    }

    @Test func partialSavesAndAnOlderFullSnapshotMergeInRevisionOrder() async throws {
        let persistence = ControlledPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let baseline = completion(time: 10)
        let earlier = completion(time: 20)
        let later = completion(time: 30)
        let load = Task { await history.load() }
        guard case .load(let loadID) = await persistence.nextRequest() else {
            Issue.record("Expected load")
            return
        }
        let first = Task { try await history.record(earlier) }
        guard case .record(let firstID, _) = await persistence.nextRequest() else {
            Issue.record("Expected first save")
            return
        }
        let second = Task { try await history.record(later) }
        guard case .record(let secondID, _) = await persistence.nextRequest() else {
            Issue.record("Expected second save")
            return
        }

        await persistence.commitRecordButFailSnapshot(secondID, completion: later, revision: 3)
        try await second.value
        await persistence.commitRecordButFailSnapshot(firstID, completion: earlier, revision: 2)
        try await first.value
        #expect(history.completions.map(\.id) == [later.id, earlier.id])

        await persistence.succeedLoad(loadID, revision: 1, completions: [baseline])
        await load.value
        #expect(history.completions.map(\.id) == [later.id, earlier.id, baseline.id])

        let refresh = Task { await history.retryLoading() }
        guard case .load(let refreshID) = await persistence.nextRequest() else {
            Issue.record("Expected refresh")
            return
        }
        await persistence.succeedLoad(refreshID, revision: 4, completions: [later, earlier, baseline])
        await refresh.value
        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [later.id, earlier.id, baseline.id])
    }

    @Test func olderLoadCannotOverwriteNewerDurableSave() async throws {
        let item = completion()
        let persistence = SuspendedPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let load = Task { await history.load() }
        await persistence.waitUntilLoadStarts()

        try await history.record(item)
        #expect(history.completions.map(\.id) == [item.id])
        await persistence.resumeLoad(revision: 1)
        await load.value

        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
    }

    @Test func cancelledInitialLoadRestoresIdleStateWithoutPublishingStaleData() async {
        let persistence = SuspendedPracticeHistoryPersistence()
        let history = PracticeHistoryStore(persistence: persistence)
        let load = Task { await history.load() }
        await persistence.waitUntilLoadStarts()

        load.cancel()
        await persistence.resumeLoad(completions: [completion()])
        await load.value

        #expect(history.status == .idle)
        #expect(history.completions.isEmpty)
    }

    @Test func readFailureKeepsPreviouslyLoadedHistoryAndCanRetry() async throws {
        let item = completion()
        let persistence = InMemoryPracticeHistoryPersistence(completions: [item])
        let history = PracticeHistoryStore(persistence: persistence)
        await history.load()
        await persistence.failNextRead()

        await history.retryLoading()
        #expect(history.status == .unavailable)
        #expect(history.completions.map(\.id) == [item.id])

        await history.retryLoading()
        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
    }

    @Test func coreDataPersistsAcrossReopenAndDeduplicatesAttemptIdentity() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let item = completion()

        do {
            let history = makeHistory(storeURL: storeURL, suite: suite)
            #expect(history.status == .idle)
            await history.load()
            #expect(history.status == .ready)
            try await history.record(item)
            try await history.record(item)
            #expect(history.completions.map(\.id) == [item.id])
        }

        let reopened = makeHistory(storeURL: storeURL, suite: suite)
        await reopened.load()
        #expect(reopened.status == .ready)
        #expect(reopened.completions.map(\.id) == [item.id])
        #expect(reopened.completions.first?.dialogueExternalID == item.dialogueExternalID)
        #expect(reopened.completions.first?.durationSeconds == item.durationSeconds)
    }

    @Test func concurrentCoreDataInitializationAndSavesPreserveAllAttemptIDs() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let persistence = CoreDataPracticeHistoryPersistence(storeURL: storeURL, legacySuiteName: suite)
        let migratedAttempt = completion(id: UUID(), time: -1, dialogueID: "legacy-dialogue")
        defaults.set(
            try JSONEncoder().encode([migratedAttempt, migratedAttempt]),
            forKey: "practice.completions"
        )

        async let firstLoad = persistence.load()
        async let secondLoad = persistence.load()
        let (firstSnapshot, secondSnapshot) = try await (firstLoad, secondLoad)
        #expect(firstSnapshot.completions.map(\.id) == [migratedAttempt.id])
        #expect(secondSnapshot.completions.map(\.id) == [migratedAttempt.id])
        #expect(defaults.data(forKey: "practice.completions") == nil)

        let repeatedAttempt = completion(id: UUID(), time: 500)
        let attempts = (0..<30).map { completion(time: Double($0)) } + [repeatedAttempt, repeatedAttempt]
        try await withThrowingTaskGroup(of: PracticeHistoryRecordOutcome.self) { group in
            for attempt in attempts {
                group.addTask { try await persistence.record(attempt) }
            }
            for try await _ in group {}
        }

        let reopened = try await persistence.load()
        #expect(reopened.completions.count == 32)
        #expect(reopened.completions.filter { $0.id == migratedAttempt.id }.count == 1)
        #expect(reopened.completions.filter { $0.id == repeatedAttempt.id }.count == 1)
        #expect(Set(reopened.completions.map(\.id)).count == 32)
    }

    @Test func malformedCoreDataRecordIsReportedInsteadOfDropped() throws {
        let entity = NSEntityDescription()
        entity.name = "PracticeCompletionRecord"
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        entity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("lessonID", type: .integer64AttributeType),
            attribute("lessonNo", type: .integer64AttributeType),
            attribute("dialogueExternalID", type: .stringAttributeType),
            attribute("completedAt", type: .dateAttributeType),
        ]
        let record = NSManagedObject(entity: entity, insertInto: nil)
        record.setValue(UUID(), forKey: "id")
        record.setValue(Int64(7), forKey: "lessonID")
        record.setValue("dialogue-1", forKey: "dialogueExternalID")
        record.setValue(Date.now, forKey: "completedAt")

        do {
            _ = try CoreDataPracticeHistoryPersistence.decodeRecord(record)
            Issue.record("Expected the missing lesson number to be rejected")
        } catch PracticeHistoryError.malformedRecord {
            // Malformed history fails visibly instead of appearing complete but shortened.
        }
    }

    @Test func legacyMigrationMergesExistingIDsAndRemovesSourceAfterDurableSave() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let alreadyStored = completion(id: UUID(), time: 100)
        let legacyOnly = completion(id: UUID(), time: 200, dialogueID: "dialogue-2")

        do {
            let history = makeHistory(storeURL: storeURL, suite: suite)
            await history.load()
            try await history.record(alreadyStored)
        }
        defaults.set(
            try JSONEncoder().encode([alreadyStored, legacyOnly, legacyOnly]),
            forKey: "practice.completions"
        )

        let migrated = makeHistory(storeURL: storeURL, suite: suite)
        await migrated.load()
        #expect(migrated.status == .ready)
        #expect(Set(migrated.completions.map(\.id)) == Set([alreadyStored.id, legacyOnly.id]))
        #expect(defaults.data(forKey: "practice.completions") == nil)

        let reopened = makeHistory(storeURL: storeURL, suite: suite)
        await reopened.load()
        #expect(reopened.completions.count == 2)
        #expect(Set(reopened.completions.map(\.id)) == Set([alreadyStored.id, legacyOnly.id]))
    }

    @Test func failedStoreOpenRetainsLegacyDataAndCanRetry() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let blocker = FileManager.default.temporaryDirectory
            .appendingPathComponent("KoeLoopHistoryBlocker-\(UUID())")
        try Data("file, not directory".utf8).write(to: blocker)
        let storeURL = blocker.appendingPathComponent("progress.sqlite")
        let item = completion()
        defaults.set(try JSONEncoder().encode([item]), forKey: "practice.completions")

        let history = makeHistory(storeURL: storeURL, suite: suite)
        await history.load()
        #expect(history.status == .unavailable)
        #expect(defaults.data(forKey: "practice.completions") != nil)
        await #expect(throws: (any Error).self) {
            try await history.record(item)
        }

        try FileManager.default.removeItem(at: blocker)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        async let firstRetry = history.retryLoading()
        async let secondRetry = history.retryLoading()
        _ = await (firstRetry, secondRetry)
        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
        #expect(defaults.data(forKey: "practice.completions") == nil)
    }

    @Test func failedLegacyMigrationRetainsSourceAndCanRetryIdempotently() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let item = completion()
        defaults.set(Data("{ invalid".utf8), forKey: "practice.completions")

        let history = makeHistory(storeURL: storeURL, suite: suite)
        await history.load()
        #expect(history.status == .unavailable)
        #expect(defaults.data(forKey: "practice.completions") == Data("{ invalid".utf8))

        defaults.set(try JSONEncoder().encode([item, item]), forKey: "practice.completions")
        await history.retryLoading()
        #expect(history.status == .ready)
        #expect(history.completions.map(\.id) == [item.id])
        #expect(defaults.data(forKey: "practice.completions") == nil)

        let reopened = makeHistory(storeURL: storeURL, suite: suite)
        await reopened.load()
        #expect(reopened.status == .ready)
        #expect(reopened.completions.map(\.id) == [item.id])
    }

    @Test func failedLegacyMigrationWriteRetainsSourceAndRetriesAgainstWritableStore() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let item = completion()

        do {
            let initializedStore = makeHistory(storeURL: storeURL, suite: suite)
            await initializedStore.load()
            #expect(initializedStore.status == .ready)
        }
        defaults.set(try JSONEncoder().encode([item]), forKey: "practice.completions")

        let failedMigration = makeHistory(storeURL: storeURL, suite: suite, readOnly: true)
        await failedMigration.load()
        #expect(failedMigration.status == .unavailable)
        #expect(defaults.data(forKey: "practice.completions") != nil)

        let retried = makeHistory(storeURL: storeURL, suite: suite)
        await retried.load()
        #expect(retried.status == .ready)
        #expect(retried.completions.map(\.id) == [item.id])
        #expect(defaults.data(forKey: "practice.completions") == nil)

        let reopened = makeHistory(storeURL: storeURL, suite: suite)
        await reopened.load()
        #expect(reopened.status == .ready)
        #expect(reopened.completions.map(\.id) == [item.id])
    }

    @Test func failedCoreDataWriteDoesNotPublishAndCanBeRecoveredByReopen() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let saved = completion()
        let notSaved = completion(dialogueID: "dialogue-2")

        do {
            let writable = makeHistory(storeURL: storeURL, suite: suite)
            await writable.load()
            try await writable.record(saved)
        }

        let readOnly = makeHistory(storeURL: storeURL, suite: suite, readOnly: true)
        await readOnly.load()
        #expect(readOnly.status == .ready)
        await #expect(throws: (any Error).self) {
            try await readOnly.record(notSaved)
        }

        #expect(readOnly.status == .unavailable)
        #expect(readOnly.completions.map(\.id) == [saved.id])

        let reopened = makeHistory(storeURL: storeURL, suite: suite)
        await reopened.load()
        #expect(reopened.status == .ready)
        #expect(reopened.completions.map(\.id) == [saved.id])
    }

    @Test func durableWriteSurvivesSnapshotFetchFailureAndRetryDoesNotDuplicate() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let storeURL = temporaryStoreURL()
        let malformedID = UUID()
        try await seedMalformedRecord(id: malformedID, at: storeURL)

        let history = makeHistory(storeURL: storeURL, suite: suite)
        await history.load()
        #expect(history.status == .unavailable)

        let saved = completion(dialogueID: "durable-before-snapshot")
        try await history.record(saved)
        #expect(history.status == .savedButSnapshotUnavailable)
        #expect(history.completions.map(\.id) == [saved.id])
        #expect(try await persistedCount(for: saved.id, at: storeURL) == 1)

        try await history.record(saved)
        #expect(history.completions.map(\.id) == [saved.id])
        #expect(try await persistedCount(for: saved.id, at: storeURL) == 1)

        try await repairMalformedRecord(id: malformedID, at: storeURL)
        await history.retryLoading()
        #expect(history.status == .ready)
        #expect(Set(history.completions.map(\.id)) == Set([saved.id, malformedID]))
    }

    private func seedMalformedRecord(id: UUID, at storeURL: URL) async throws {
        let container = try await openInspectionContainer(at: storeURL)
        let context = container.newBackgroundContext()
        try await context.perform {
            let record = NSEntityDescription.insertNewObject(
                forEntityName: "PracticeCompletionRecord",
                into: context
            )
            record.setValue(id, forKey: "id")
            record.setValue(Int64(7), forKey: "lessonID")
            record.setValue(Int64(8), forKey: "lessonNo")
            record.setValue("malformed", forKey: "dialogueExternalID")
            record.setValue(Date.now, forKey: "completedAt")
            record.setValue(-1.0, forKey: "durationSeconds")
            try context.save()
            context.reset()
        }
        try closeInspectionContainer(container)
    }

    private func persistedCount(for id: UUID, at storeURL: URL) async throws -> Int {
        let container = try await openInspectionContainer(at: storeURL)
        let context = container.newBackgroundContext()
        let count = try await context.perform {
            let request = NSFetchRequest<NSManagedObject>(entityName: "PracticeCompletionRecord")
            request.predicate = NSPredicate(format: "id == %@", id as NSUUID)
            return try context.count(for: request)
        }
        try closeInspectionContainer(container)
        return count
    }

    private func repairMalformedRecord(id: UUID, at storeURL: URL) async throws {
        let container = try await openInspectionContainer(at: storeURL)
        let context = container.newBackgroundContext()
        try await context.perform {
            let request = NSFetchRequest<NSManagedObject>(entityName: "PracticeCompletionRecord")
            request.predicate = NSPredicate(format: "id == %@", id as NSUUID)
            guard let record = try context.fetch(request).first else {
                throw PracticeHistoryError.malformedRecord
            }
            record.setValue(0.0, forKey: "durationSeconds")
            try context.save()
            context.reset()
        }
        try closeInspectionContainer(container)
    }

    private func openInspectionContainer(at storeURL: URL) async throws -> NSPersistentContainer {
        try FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let container = CoreDataPracticeHistoryPersistence.makePersistentContainer()
        let description = NSPersistentStoreDescription(url: storeURL)
        description.type = NSSQLiteStoreType
        container.persistentStoreDescriptions = [description]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            container.loadPersistentStores { _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        return container
    }

    private func closeInspectionContainer(_ container: NSPersistentContainer) throws {
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }
}

private actor PreparationWaitGate {
    private var held = false
    private var waitContinuation: CheckedContinuation<Void, Never>?
    private var heldWaiters: [CheckedContinuation<Void, Never>] = []

    func hold() async {
        held = true
        for waiter in heldWaiters {
            waiter.resume()
        }
        heldWaiters.removeAll()
        await withCheckedContinuation { waitContinuation = $0 }
    }

    func waitUntilHeld() async {
        if held { return }
        await withCheckedContinuation { heldWaiters.append($0) }
    }

    func release() {
        waitContinuation?.resume()
        waitContinuation = nil
    }
}
