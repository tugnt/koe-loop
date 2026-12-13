import CoreData
import Foundation

nonisolated protocol PracticeHistoryPersisting: Sendable {
    func load() async throws -> PracticeHistorySnapshot
    func record(_ completion: PracticeCompletion) async throws -> PracticeHistoryRecordOutcome
}

nonisolated struct PracticeHistorySnapshot: Sendable {
    let revision: UInt64
    let completions: [PracticeCompletion]
}

nonisolated enum PracticeHistoryRecordOutcome: Sendable {
    case saved(PracticeHistorySnapshot)
    case savedButSnapshotUnavailable(PracticeCompletion, revision: UInt64)
}

nonisolated struct PreparationTaskSlot {
    struct Operation {
        let id: UUID
        let task: Task<Void, Error>
    }

    private(set) var current: Operation?

    mutating func install(_ task: Task<Void, Error>) -> UUID {
        let id = UUID()
        current = Operation(id: id, task: task)
        return id
    }

    mutating func clear(ifCurrent id: UUID) {
        // A waiter for a failed operation can resume after a retry has been installed.
        guard current?.id == id else { return }
        current = nil
    }
}

actor CoreDataPracticeHistoryPersistence: PracticeHistoryPersisting {
    private let storeURL: URL?
    private let legacySuiteName: String?
    private let readOnly: Bool

    private var container: NSPersistentContainer?
    private var context: NSManagedObjectContext?
    private var storeIsLoaded = false
    private var migrationIsComplete = false
    private var isPrepared = false
    private var preparationSlot = PreparationTaskSlot()
    private var revision: UInt64 = 0

    private static let storageKey = "practice.completions"
    private static let entityName = "PracticeCompletionRecord"

    init() {
        let supportDirectory = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first
        storeURL = supportDirectory?.appendingPathComponent("KoeLoopProgress.sqlite")
        legacySuiteName = nil
        readOnly = false
    }

    init(storeURL: URL?, legacySuiteName: String? = nil, readOnly: Bool = false) {
        self.storeURL = storeURL
        self.legacySuiteName = legacySuiteName
        self.readOnly = readOnly
    }

    func load() async throws -> PracticeHistorySnapshot {
        try await prepare()
        try Task.checkCancellation()

        let context = try requiredContext()
        let operationRevision = reserveRevision()
        let completions = try await context.perform(schedule: .enqueued) {
            do {
                let result = try Self.fetch(from: context)
                context.reset()
                return result
            } catch {
                context.rollback()
                context.reset()
                throw error
            }
        }
        try Task.checkCancellation()
        return PracticeHistorySnapshot(revision: operationRevision, completions: completions)
    }

    func record(_ completion: PracticeCompletion) async throws -> PracticeHistoryRecordOutcome {
        try await prepare()
        try Task.checkCancellation()

        let context = try requiredContext()
        let operationRevision = reserveRevision()
        let outcome: PracticeHistoryRecordOutcome = try await context.perform(schedule: .enqueued) {
            var completionIsDurable = false
            do {
                let request = NSFetchRequest<NSManagedObject>(entityName: Self.entityName)
                request.predicate = NSPredicate(format: "id == %@", completion.id as NSUUID)
                request.fetchLimit = 1

                if try context.fetch(request).isEmpty {
                    let record = NSEntityDescription.insertNewObject(
                        forEntityName: Self.entityName,
                        into: context
                    )
                    Self.apply(completion, to: record)
                    try context.save()
                    completionIsDurable = true
                } else {
                    completionIsDurable = true
                }

                do {
                    let result = try Self.fetch(from: context)
                    context.reset()
                    return .saved(PracticeHistorySnapshot(revision: operationRevision, completions: result))
                } catch {
                    // A fetch failure cannot roll back the save that already committed.
                    context.reset()
                    guard completionIsDurable else { throw error }
                    return .savedButSnapshotUnavailable(completion, revision: operationRevision)
                }
            } catch {
                context.rollback()
                context.reset()
                throw error
            }
        }

        // Once the Core Data block has been queued, allow it to finish durably even if
        // its caller is cancelled. A later retry uses the same attempt UUID and is idempotent.
        return outcome
    }

    private func prepare() async throws {
        if isPrepared {
            return
        }

        if let operation = preparationSlot.current {
            do {
                try await operation.task.value
                isPrepared = true
                preparationSlot.clear(ifCurrent: operation.id)
                try Task.checkCancellation()
                return
            } catch {
                preparationSlot.clear(ifCurrent: operation.id)
                throw error
            }
        }

        let task = Task { try await self.openStoreAndMigrateLegacyHistory() }
        let operationID = preparationSlot.install(task)
        do {
            try await task.value
            isPrepared = true
            preparationSlot.clear(ifCurrent: operationID)
            try Task.checkCancellation()
        } catch {
            preparationSlot.clear(ifCurrent: operationID)
            throw error
        }
    }

    private func openStoreAndMigrateLegacyHistory() async throws {
        if !storeIsLoaded {
            try await openStore()
        }
        if !migrationIsComplete {
            try await migrateLegacyHistory()
            migrationIsComplete = true
        }
    }

    private func openStore() async throws {
        guard let storeURL else { throw PracticeHistoryError.unavailable }
        try FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let container = Self.makePersistentContainer()
        let description = NSPersistentStoreDescription(url: storeURL)
        description.type = NSSQLiteStoreType
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        if readOnly {
            description.setOption(true as NSNumber, forKey: NSReadOnlyPersistentStoreOption)
        }
        container.persistentStoreDescriptions = [description]
        self.container = container

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                container.loadPersistentStores { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch {
            self.container = nil
            throw error
        }

        let context = container.newBackgroundContext()
        self.context = context
        storeIsLoaded = true
    }

    private func migrateLegacyHistory() async throws {
        let defaults: UserDefaults
        if let legacySuiteName {
            guard let suiteDefaults = UserDefaults(suiteName: legacySuiteName) else {
                throw PracticeHistoryError.unavailable
            }
            defaults = suiteDefaults
        } else {
            defaults = .standard
        }
        guard let data = defaults.data(forKey: Self.storageKey) else { return }
        let legacy = try JSONDecoder().decode([PracticeCompletion].self, from: data)
        let context = try requiredContext()

        try await context.perform(schedule: .enqueued) {
            do {
                let request = NSFetchRequest<NSManagedObject>(entityName: Self.entityName)
                request.propertiesToFetch = ["id"]
                let existingRecords = try context.fetch(request)
                var knownIDs = Set(
                    try existingRecords.map { record -> UUID in
                        guard let id = record.value(forKey: "id") as? UUID else {
                            throw PracticeHistoryError.malformedRecord
                        }
                        return id
                    })

                for completion in legacy where knownIDs.insert(completion.id).inserted {
                    let record = NSEntityDescription.insertNewObject(
                        forEntityName: Self.entityName,
                        into: context
                    )
                    Self.apply(completion, to: record)
                }
                if context.hasChanges {
                    try context.save()
                }
                context.reset()
            } catch {
                context.rollback()
                context.reset()
                throw error
            }
        }

        // Remove the legacy payload only after its rows are durably committed to SQLite.
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func requiredContext() throws -> NSManagedObjectContext {
        guard let context else { throw PracticeHistoryError.unavailable }
        return context
    }

    private func reserveRevision() -> UInt64 {
        revision &+= 1
        return revision
    }

    static func makePersistentContainer() -> NSPersistentContainer {
        let model = NSManagedObjectModel()
        let entity = NSEntityDescription()
        entity.name = entityName
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        entity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("lessonID", type: .integer64AttributeType),
            attribute("lessonNo", type: .integer64AttributeType),
            attribute("dialogueExternalID", type: .stringAttributeType),
            attribute("completedAt", type: .dateAttributeType),
            attribute("lessonTitle", type: .stringAttributeType, optional: true),
            attribute("dialogueNo", type: .integer64AttributeType, optional: true),
            attribute("dialogueTitle", type: .stringAttributeType, optional: true),
            attribute("durationSeconds", type: .doubleAttributeType, optional: true),
        ]
        entity.uniquenessConstraints = [["id"]]
        model.entities = [entity]
        return NSPersistentContainer(name: "KoeLoopProgress", managedObjectModel: model)
    }

    private static func attribute(
        _ name: String,
        type: NSAttributeType,
        optional: Bool = false
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = optional
        return attribute
    }

    private static func apply(_ completion: PracticeCompletion, to record: NSManagedObject) {
        record.setValue(completion.id, forKey: "id")
        record.setValue(Int64(completion.lessonID), forKey: "lessonID")
        record.setValue(Int64(completion.lessonNo), forKey: "lessonNo")
        record.setValue(completion.dialogueExternalID, forKey: "dialogueExternalID")
        record.setValue(completion.completedAt, forKey: "completedAt")
        record.setValue(completion.lessonTitle, forKey: "lessonTitle")
        record.setValue(completion.dialogueNo.map { Int64($0) }, forKey: "dialogueNo")
        record.setValue(completion.dialogueTitle, forKey: "dialogueTitle")
        record.setValue(completion.durationSeconds, forKey: "durationSeconds")
    }

    private static func fetch(from context: NSManagedObjectContext) throws -> [PracticeCompletion] {
        let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
        request.sortDescriptors = [NSSortDescriptor(key: "completedAt", ascending: false)]
        return try context.fetch(request).map(decodeRecord)
    }

    static func decodeRecord(_ record: NSManagedObject) throws -> PracticeCompletion {
        guard let id = record.value(forKey: "id") as? UUID,
            let externalID = record.value(forKey: "dialogueExternalID") as? String,
            !externalID.isEmpty,
            let completedAt = record.value(forKey: "completedAt") as? Date,
            let lessonID = record.value(forKey: "lessonID") as? NSNumber,
            let lessonNo = record.value(forKey: "lessonNo") as? NSNumber
        else {
            throw PracticeHistoryError.malformedRecord
        }
        return PracticeCompletion(
            id: id,
            lessonID: lessonID.intValue,
            lessonNo: lessonNo.intValue,
            dialogueExternalID: externalID,
            completedAt: completedAt,
            lessonTitle: try optionalString(record.value(forKey: "lessonTitle")),
            dialogueNo: try optionalInteger(record.value(forKey: "dialogueNo")),
            dialogueTitle: try optionalString(record.value(forKey: "dialogueTitle")),
            durationSeconds: try optionalDuration(record.value(forKey: "durationSeconds"))
        )
    }

    private static func optionalString(_ value: Any?) throws -> String? {
        guard let value else { return nil }
        guard let value = value as? String else { throw PracticeHistoryError.malformedRecord }
        return value
    }

    private static func optionalInteger(_ value: Any?) throws -> Int? {
        guard let value else { return nil }
        guard let value = value as? NSNumber else { throw PracticeHistoryError.malformedRecord }
        return value.intValue
    }

    private static func optionalDuration(_ value: Any?) throws -> Double? {
        guard let value else { return nil }
        guard let value = value as? NSNumber else { throw PracticeHistoryError.malformedRecord }
        let seconds = value.doubleValue
        guard seconds.isFinite, seconds >= 0 else { throw PracticeHistoryError.malformedRecord }
        return seconds
    }
}
