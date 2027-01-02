part of 'local_database_service.dart';

extension _LocalDatabaseTables on LocalDatabaseService {
  Future<void> _createPatientsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS patients (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        firstName TEXT NOT NULL DEFAULT '',
        lastName TEXT NOT NULL DEFAULT '',
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        gender TEXT NOT NULL DEFAULT '',
        dateOfBirth INTEGER NOT NULL,
        diagnosis TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        oldId TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        addressLat REAL,
        addressLng REAL,
        abhaNumber TEXT NOT NULL DEFAULT '',
        abhaAddress TEXT NOT NULL DEFAULT '',
        abhaVerifiedAt INTEGER,
        abhaEdited INTEGER NOT NULL DEFAULT 0,
        aadhaarLast4 TEXT,
        aadhaarConsentAt INTEGER,
        packageBalance REAL NOT NULL DEFAULT 0,
        isArchived INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER,
        assignedDoctorUids TEXT NOT NULL DEFAULT ''
      )
    ''');
  }

  Future<void> _createVisitsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS visits (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL,
        scheduledStart INTEGER NOT NULL,
        durationMinutes INTEGER NOT NULL DEFAULT 30,
        address TEXT NOT NULL DEFAULT '',
        latitude REAL,
        longitude REAL,
        mapsLink TEXT,
        visitType TEXT NOT NULL DEFAULT 'clinic'
          CHECK (visitType IN ('clinic', 'home')),
        status TEXT NOT NULL DEFAULT 'scheduled'
          CHECK (status IN ('scheduled', 'completed', 'cancelled', 'missed')),
        isPaid INTEGER NOT NULL DEFAULT 0,
        amountCharged REAL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        invoiceId TEXT,
        packageId TEXT,
        groupId TEXT,
        treatmentType TEXT,
        therapistNotes TEXT,
        therapistNotesAt INTEGER,
        givenStart INTEGER,
        quietStart INTEGER,
        reminderStatus TEXT,
        calendarEventId TEXT,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER,
        FOREIGN KEY (patientId) REFERENCES patients (id) ON DELETE RESTRICT
      )
    ''');
  }

  Future<void> _createRevenueEntriesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS revenue_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        date INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'miscellaneous'
          CHECK (type IN ('visit', 'online', 'miscellaneous')),
        kind TEXT NOT NULL DEFAULT 'income',
        payer TEXT,
        paymentMode TEXT,
        category TEXT,
        procedure TEXT,
        patientId TEXT,
        visitId TEXT,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createPendingPaymentsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pending_payments (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        date INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        isPaid INTEGER NOT NULL DEFAULT 0,
        payer TEXT,
        patientId TEXT,
        visitId TEXT,
        notes TEXT,
        isActive INTEGER NOT NULL DEFAULT 1,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createMedicinesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS medicines (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        unit TEXT NOT NULL DEFAULT '',
        currentStock INTEGER NOT NULL DEFAULT 0,
        reorderThreshold INTEGER NOT NULL DEFAULT 10,
        goodStockLevel INTEGER,
        unitPrice REAL,
        supplierName TEXT,
        batchNumber TEXT,
        expiryDate INTEGER,
        lowStockNotifiedAt INTEGER,
        expiryNotifiedAt INTEGER,
        imageUrl TEXT,
        receiptStoragePath TEXT,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createStockTransactionsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_transactions (
        id TEXT PRIMARY KEY,
        medicineId TEXT NOT NULL,
        doctorId TEXT NOT NULL DEFAULT '',
        type TEXT NOT NULL DEFAULT 'restock'
          CHECK (type IN ('restock', 'dispense', 'adjustment', 'expired_writeoff')),
        quantity INTEGER NOT NULL DEFAULT 0,
        resultingStock INTEGER NOT NULL DEFAULT 0,
        note TEXT,
        linkedVisitId TEXT,
        batchNumber TEXT,
        expiryDate INTEGER,
        unitCost REAL,
        supplierName TEXT,
        billKey TEXT,
        groupId TEXT,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER,
        FOREIGN KEY (medicineId) REFERENCES medicines (id) ON DELETE RESTRICT
      )
    ''');
  }

  Future<void> _createSyncStateTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_state (
        collectionName TEXT PRIMARY KEY,
        lastSyncTime INTEGER NOT NULL DEFAULT 0,
        hasCompletedInitialMigration INTEGER NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _createAppMetaTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  /// Files waiting to go to Firebase Cloud Storage (see StorageSyncQueue).
  ///
  /// Deliberately NOT in [LocalDatabaseService.wipeAllLocalData]: unlike the
  /// Firestore cache, a staged file exists nowhere else, so wiping this table
  /// would lose it. `localPath` is relative to the staging root, because an
  /// absolute path can go stale when the OS moves the app container.
  Future<void> _createPendingUploadsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pending_uploads (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL,
        patientId TEXT,
        kind TEXT NOT NULL,
        localPath TEXT NOT NULL,
        contentType TEXT NOT NULL,
        compress INTEGER NOT NULL DEFAULT 0,
        linkCollection TEXT,
        linkDocId TEXT,
        linkField TEXT,
        linkHandler TEXT,
        linkArgs TEXT,
        replacePath TEXT,
        deleteLocalAfter INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'uploading', 'done', 'failed', 'cancelled')),
        attempts INTEGER NOT NULL DEFAULT 0,
        lastError TEXT,
        resultPath TEXT,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL
      )
    ''');
  }

  /// Where each generated invoice / prescription PDF went in Cloud Storage
  /// (see GeneratedDocumentSync). Not cleared by
  /// [LocalDatabaseService.wipeAllLocalData]: the path is only recorded here.
  Future<void> _createGeneratedDocumentsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS generated_documents (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        type TEXT NOT NULL DEFAULT '',
        documentNumber TEXT NOT NULL DEFAULT '',
        storagePath TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _createConsultationNotesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS consultation_notes (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        visitId TEXT NOT NULL DEFAULT '',
        transcript TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        chiefComplaint TEXT NOT NULL DEFAULT '',
        symptoms TEXT NOT NULL DEFAULT '[]',
        diagnosisSuggestions TEXT NOT NULL DEFAULT '[]',
        medicines TEXT NOT NULL DEFAULT '[]',
        advice TEXT NOT NULL DEFAULT '',
        followUpDate INTEGER,
        vitals TEXT NOT NULL DEFAULT '{}',
        physio TEXT NOT NULL DEFAULT '{}',
        confidenceNote TEXT NOT NULL DEFAULT '',
        consentGiven INTEGER NOT NULL DEFAULT 1,
        consentAt INTEGER,
        audioStoragePath TEXT,
        scanFileIds TEXT NOT NULL DEFAULT '[]',
        status TEXT NOT NULL DEFAULT 'draft'
          CHECK (status IN ('draft', 'confirmed', 'discarded')),
        createdAt INTEGER NOT NULL,
        confirmedAt INTEGER,
        confirmedByUid TEXT,
        updatedAt INTEGER,
        specialty TEXT NOT NULL DEFAULT '',
        queueEntryId TEXT,
        authorUid TEXT NOT NULL DEFAULT '',
        editedAt INTEGER,
        editedByUid TEXT,
        syncStatus TEXT NOT NULL DEFAULT 'local'
      )
    ''');
  }

  Future<void> _createEmailLogTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS email_log (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT,
        visitId TEXT,
        recipientEmail TEXT NOT NULL DEFAULT '',
        recipientName TEXT,
        subject TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'sent', 'failed')),
        gmailMessageId TEXT,
        gmailThreadId TEXT,
        failureReason TEXT,
        senderEmail TEXT NOT NULL DEFAULT '',
        attemptedAt INTEGER NOT NULL,
        sentAt INTEGER,
        createdAt INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createWalkInQueueTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS walk_in_queue (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT,
        walkInName TEXT,
        walkInPhone TEXT,
        tokenNumber INTEGER NOT NULL DEFAULT 0,
        queueDate TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'waiting',
        priority TEXT NOT NULL DEFAULT 'normal',
        reason TEXT,
        checkedInAt INTEGER NOT NULL,
        travelStartedAt INTEGER,
        arrivedAt INTEGER,
        calledAt INTEGER,
        consultationStartedAt INTEGER,
        completedAt INTEGER,
        linkedVisitId TEXT,
        groupId TEXT,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createHomeopathySessionNotesTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS homeopathy_session_notes (
        id TEXT PRIMARY KEY,
        patientId TEXT NOT NULL DEFAULT '',
        doctorId TEXT NOT NULL DEFAULT '',
        visitId TEXT NOT NULL DEFAULT '',
        sessionDate INTEGER NOT NULL,
        problemToday TEXT NOT NULL DEFAULT '',
        symptomStatus TEXT NOT NULL DEFAULT 'unspecified',
        symptomDetails TEXT NOT NULL DEFAULT '',
        oldSymptomsReturned TEXT NOT NULL DEFAULT '',
        newSymptoms TEXT NOT NULL DEFAULT '',
        modalitiesToday TEXT NOT NULL DEFAULT '',
        mentalStateToday TEXT NOT NULL DEFAULT '',
        generalsToday TEXT NOT NULL DEFAULT '',
        complianceNotes TEXT NOT NULL DEFAULT '',
        intercurrentIllness TEXT NOT NULL DEFAULT '',
        responseToRemedy TEXT NOT NULL DEFAULT 'notApplicable',
        heringsLawObservation TEXT NOT NULL DEFAULT '',
        clinicalImpression TEXT NOT NULL DEFAULT '',
        remedyGiven TEXT NOT NULL DEFAULT '',
        potency TEXT NOT NULL DEFAULT '',
        repetition TEXT NOT NULL DEFAULT '',
        adviceGiven TEXT NOT NULL DEFAULT '',
        nextFollowUpDate INTEGER,
        transcript TEXT NOT NULL DEFAULT '',
        confidenceNote TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createHomeopathyCaseSheetsTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS homeopathy_case_sheets (
        id TEXT PRIMARY KEY,
        patientId TEXT NOT NULL DEFAULT '',
        doctorId TEXT NOT NULL DEFAULT '',
        caseDate INTEGER NOT NULL,
        caseType TEXT NOT NULL DEFAULT 'chronic',
        isCompleted INTEGER NOT NULL DEFAULT 0,
        chiefProblem TEXT NOT NULL DEFAULT '',
        priority TEXT NOT NULL DEFAULT 'normal',
        consultationReason TEXT NOT NULL DEFAULT '',
        referralSource TEXT NOT NULL DEFAULT '',
        priorHomeopathyExperience TEXT NOT NULL DEFAULT '',
        patientPerceivedCause TEXT NOT NULL DEFAULT '',
        overview TEXT NOT NULL DEFAULT '{}',
        chiefComplaint TEXT NOT NULL DEFAULT '{}',
        modalities TEXT NOT NULL DEFAULT '{}',
        generalSymptoms TEXT NOT NULL DEFAULT '{}',
        physicalSymptoms TEXT NOT NULL DEFAULT '{}',
        femaleReproductive TEXT NOT NULL DEFAULT '{}',
        mentalEmotional TEXT NOT NULL DEFAULT '{}',
        dreamsSleep TEXT NOT NULL DEFAULT '{}',
        sexualHistory TEXT NOT NULL DEFAULT '{}',
        medicalHistory TEXT NOT NULL DEFAULT '{}',
        physicalExamination TEXT NOT NULL DEFAULT '{}',
        investigations TEXT NOT NULL DEFAULT '{}',
        peculiarSymptoms TEXT NOT NULL DEFAULT '',
        prescriptionNotes TEXT NOT NULL DEFAULT '{}',
        repertorizationNotes TEXT NOT NULL DEFAULT '',
        miasmaticTendency TEXT NOT NULL DEFAULT '',
        suggestedRemedies TEXT NOT NULL DEFAULT '',
        followUp TEXT NOT NULL DEFAULT '{}',
        additionalNotes TEXT NOT NULL DEFAULT '',
        caseSheetCategory TEXT NOT NULL DEFAULT 'general',
        childhoodHistory TEXT NOT NULL DEFAULT '{}',
        childrenCaseSheet TEXT NOT NULL DEFAULT '{}',
        femaleEndocrine TEXT NOT NULL DEFAULT '{}',
        acuteSheet TEXT NOT NULL DEFAULT '{}',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createDentalProcedureCatalogTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dental_procedure_catalog (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        code TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'general',
        defaultPrice REAL,
        defaultDurationMinutes INTEGER,
        requiresToothSelection INTEGER NOT NULL DEFAULT 1,
        isActive INTEGER NOT NULL DEFAULT 1,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createToothChartEntriesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tooth_chart_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        toothNumber TEXT NOT NULL DEFAULT '',
        notationSystem TEXT NOT NULL DEFAULT 'fdi',
        surface TEXT,
        condition TEXT,
        treatment TEXT,
        procedureLogId TEXT,
        visitId TEXT,
        baseEntryId TEXT,
        notes TEXT NOT NULL DEFAULT '',
        recordedAt INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createProcedureLogEntriesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS procedure_log_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        visitId TEXT,
        procedureCatalogId TEXT,
        procedureName TEXT NOT NULL DEFAULT '',
        toothNumbers TEXT NOT NULL DEFAULT '[]',
        notationSystem TEXT NOT NULL DEFAULT 'fdi',
        status TEXT NOT NULL DEFAULT 'completed',
        notes TEXT NOT NULL DEFAULT '',
        materials TEXT,
        performedAt INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  /// Oral & Maxillofacial Radiology records (studies, reports, referrers,
  /// templates, settings) as JSON documents by kind. Image files live on
  /// disk in the app's support folder, never in the database.
  /// Dental clinical records (perio exams, endo notes, consents, recalls,
  /// pain scores...) as JSON documents by kind.
  Future<void> _createDentalRecordsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dental_records (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL,
        data TEXT NOT NULL DEFAULT '{}',
        recordedAt INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dental_records_kind '
      'ON dental_records (doctorId, kind, patientId, isDeleted)',
    );
  }

  Future<void> _createRadiologyDocsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS radiology_docs (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL,
        patientId TEXT NOT NULL DEFAULT '',
        data TEXT NOT NULL DEFAULT '{}',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_radiology_docs_kind '
      'ON radiology_docs (doctorId, kind, isDeleted)',
    );
  }

  /// The Files screen: patient files and the folders people keep them in
  /// (see lib/features/files). `visibleTo` is a JSON list of person ids.
  Future<void> _createPatientFilesTables(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS patient_files (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        ownerUid TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL,
        folderId TEXT NOT NULL DEFAULT '',
        rootId TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        contentType TEXT NOT NULL DEFAULT '',
        sizeBytes INTEGER NOT NULL DEFAULT 0,
        visibleTo TEXT NOT NULL DEFAULT '[]',
        localPath TEXT NOT NULL DEFAULT '',
        storagePath TEXT NOT NULL DEFAULT '',
        cloudStatus TEXT NOT NULL DEFAULT '',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        thumb TEXT NOT NULL DEFAULT '',
        viewPath TEXT NOT NULL DEFAULT '',
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        lastSyncedAt INTEGER,
        sha256 TEXT NOT NULL DEFAULT '',
        receivedFromUid TEXT NOT NULL DEFAULT '',
        receivedFromName TEXT NOT NULL DEFAULT '',
        teeth TEXT NOT NULL DEFAULT '[]',
        note TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS file_folders (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        ownerUid TEXT NOT NULL DEFAULT '',
        parentId TEXT NOT NULL DEFAULT '',
        rootId TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        sharing TEXT NOT NULL DEFAULT 'private',
        visibleTo TEXT NOT NULL DEFAULT '[]',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createSterilizationLogEntriesTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sterilization_log_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        cycleDate INTEGER NOT NULL,
        operatorName TEXT NOT NULL DEFAULT '',
        loadDescription TEXT NOT NULL DEFAULT '',
        result TEXT NOT NULL DEFAULT 'pass',
        notes TEXT NOT NULL DEFAULT '',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        autoclaveName TEXT NOT NULL DEFAULT '',
        cycleNumber INTEGER NOT NULL DEFAULT 0,
        program TEXT NOT NULL DEFAULT '',
        temperatureC INTEGER,
        pressureKpa INTEGER,
        holdMinutes INTEGER,
        chemicalIndicator TEXT NOT NULL DEFAULT 'not_used',
        biologicalIndicator TEXT NOT NULL DEFAULT 'not_used',
        overrideReason TEXT NOT NULL DEFAULT '',
        createdBy TEXT NOT NULL DEFAULT '',
        editedAt INTEGER,
        editedBy TEXT NOT NULL DEFAULT '',
        correctionNote TEXT NOT NULL DEFAULT '',
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createTreatmentPlanLineItemsTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS treatment_plan_line_items (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        treatmentPlanId TEXT NOT NULL DEFAULT '',
        procedureCatalogId TEXT,
        procedureName TEXT NOT NULL DEFAULT '',
        toothNumbers TEXT NOT NULL DEFAULT '[]',
        estimatedPrice REAL NOT NULL DEFAULT 0,
        sequence INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'proposed',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createIndexes(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_doctor
      ON patients (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_active_created
      ON patients (isActive, isArchived, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_name_lookup
      ON patients (firstName, lastName)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_phone_lookup
      ON patients (phone)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_sync_pending
      ON patients (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_updated_at
      ON patients (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_doctor
      ON visits (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_doc_deleted_start
      ON visits (doctorId, isDeleted, scheduledStart DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_upcoming
      ON visits (isActive, isDeleted, status, scheduledStart)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_patient_history
      ON visits (patientId, isDeleted, scheduledStart DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_overlap_lookup
      ON visits (scheduledStart)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_sync_pending
      ON visits (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_updated_at
      ON visits (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_doctor
      ON revenue_entries (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_doc_deleted_date
      ON revenue_entries (doctorId, isDeleted, date DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_active_date
      ON revenue_entries (isActive, isDeleted, date DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_type
      ON revenue_entries (type)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_kind
      ON revenue_entries (kind)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_sync_pending
      ON revenue_entries (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_updated_at
      ON revenue_entries (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_doctor
      ON pending_payments (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_active_unpaid
      ON pending_payments (isActive, isPaid, date DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_sync_pending
      ON pending_payments (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_updated_at
      ON pending_payments (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_active_name
      ON medicines (isActive, name)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_category
      ON medicines (category)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_sync_pending
      ON medicines (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_updated_at
      ON medicines (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_stock_transactions_medicine_history
      ON stock_transactions (medicineId, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_stock_transactions_sync_pending
      ON stock_transactions (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_stock_transactions_updated_at
      ON stock_transactions (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_doctor
      ON email_log (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_doc_status_attempt
      ON email_log (doctorId, status, attemptedAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_gmail_msg_id
      ON email_log (gmailMessageId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_visit_id
      ON email_log (visitId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_visit
      ON consultation_notes (visitId, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_doctor
      ON consultation_notes (doctorId, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_status
      ON consultation_notes (visitId, status)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_patient
      ON consultation_notes (patientId, status, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_walk_in_queue_doctor_date
      ON walk_in_queue (doctorId, queueDate, isDeleted)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_walk_in_queue_status
      ON walk_in_queue (doctorId, queueDate, status)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_homeopathy_case_sheets_patient
      ON homeopathy_case_sheets (patientId, doctorId, caseDate DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_homeopathy_case_sheets_doctor
      ON homeopathy_case_sheets (doctorId, updatedAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_homeopathy_session_notes_patient
      ON homeopathy_session_notes (patientId, doctorId, sessionDate DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_dental_records_sync_pending
      ON dental_records (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_radiology_docs_sync_pending
      ON radiology_docs (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_uploads_status
      ON pending_uploads (doctorId, status)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_generated_documents_patient
      ON generated_documents (doctorId, patientId, type)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patient_files_recent
      ON patient_files (doctorId, isDeleted, createdAt)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patient_files_patient
      ON patient_files (doctorId, patientId, isDeleted)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patient_files_sha256
      ON patient_files (sha256)
    ''');
  }
}
