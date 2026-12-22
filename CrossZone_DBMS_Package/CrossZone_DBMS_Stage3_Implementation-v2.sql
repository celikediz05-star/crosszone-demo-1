/* ============================================================================
   YAŞAR UNIVERSITY — DEPARTMENT OF MANAGEMENT INFORMATION SYSTEMS
   MIS-3301 DATABASE MANAGEMENT SYSTEMS | STAGE-3 PHYSICAL IMPLEMENTATION
   Project : CrossZone DBMS — Relational Member Subscription & Training Session
             Management Database (CrossZone Fitness Studio, Bornova, İzmir)
   Team    : Emir Arslan (23110002021)
             Ediz Çelik (23110002046)
             Kaan Hepsümerler (23110002022)
   Platform: Microsoft SQL Server 2022 (Developer Edition) & SSMS 19
   ============================================================================ */

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   SECTION 1: DATABASE INITIALIZATION
   ============================================================================ */
USE master;
GO

IF DB_ID(N'CrossZoneDB') IS NOT NULL
BEGIN
    ALTER DATABASE CrossZoneDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE CrossZoneDB;
END;
GO

CREATE DATABASE CrossZoneDB;
GO

USE CrossZoneDB;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   SECTION 2: PHYSICAL TABLE DEFINITIONS (3NF SCHEMA — EXACT STAGE-2 MATCH)
   ============================================================================ */

-- 2.1 Membership Plans Catalog
CREATE TABLE dbo.tbl_MEMBERSHIP_PLANS (
    PlanID          INT             IDENTITY(1,1) NOT NULL,
    PlanName        NVARCHAR(50)    NOT NULL,
    DurationMonths  TINYINT         NOT NULL,
    FeeAmount       DECIMAL(10,2)   NOT NULL,
    IsActive        BIT             NOT NULL
        CONSTRAINT DF_MembershipPlans_IsActive DEFAULT (1),

    CONSTRAINT PK_MembershipPlans PRIMARY KEY CLUSTERED (PlanID),
    CONSTRAINT UQ_MembershipPlans_PlanName UNIQUE (PlanName),
    CONSTRAINT CK_MembershipPlans_DurationMonths CHECK (DurationMonths BETWEEN 1 AND 24),
    CONSTRAINT CK_MembershipPlans_FeeAmount CHECK (FeeAmount >= 0.00)
);
GO

-- 2.2 Studio Member Directory
CREATE TABLE dbo.tbl_MEMBERS (
    MemberID          INT             IDENTITY(1,1) NOT NULL,
    FirstName         NVARCHAR(50)    NOT NULL,
    LastName          NVARCHAR(50)    NOT NULL,
    PhoneNumber       NVARCHAR(15)    NOT NULL,
    Email             NVARCHAR(100)   NULL,
    RegistrationDate  DATE            NOT NULL
        CONSTRAINT DF_Members_RegistrationDate DEFAULT (CAST(GETDATE() AS DATE)),

    CONSTRAINT PK_Members PRIMARY KEY CLUSTERED (MemberID),
    CONSTRAINT UQ_Members_PhoneNumber UNIQUE (PhoneNumber),
    CONSTRAINT CK_Members_Email CHECK (Email IS NULL OR Email LIKE N'%_@%_._%')
);
GO

-- 2.3 Certified Personal Trainers Roster
CREATE TABLE dbo.tbl_TRAINERS (
    TrainerID         INT             IDENTITY(1,1) NOT NULL,
    FirstName         NVARCHAR(50)    NOT NULL,
    LastName          NVARCHAR(50)    NOT NULL,
    Specialty         NVARCHAR(50)    NOT NULL,
    PhoneNumber       NVARCHAR(15)    NOT NULL,
    HourlyRate        DECIMAL(8,2)    NOT NULL,
    EmploymentStatus  BIT             NOT NULL
        CONSTRAINT DF_Trainers_EmploymentStatus DEFAULT (1),

    CONSTRAINT PK_Trainers PRIMARY KEY CLUSTERED (TrainerID),
    CONSTRAINT UQ_Trainers_PhoneNumber UNIQUE (PhoneNumber),
    CONSTRAINT CK_Trainers_HourlyRate CHECK (HourlyRate >= 0.00)
);
GO

-- 2.4 Historical & Active Member Subscriptions (Associative Bridge: PLANS <-> MEMBERS)
CREATE TABLE dbo.tbl_SUBSCRIPTIONS (
    SubscriptionID  INT             IDENTITY(1,1) NOT NULL,
    PlanID          INT             NOT NULL,
    MemberID        INT             NOT NULL,
    StartDate       DATE            NOT NULL,
    EndDate         DATE            NOT NULL,
    PaidAmount      DECIMAL(10,2)   NOT NULL,

    CONSTRAINT PK_Subscriptions PRIMARY KEY CLUSTERED (SubscriptionID),
    CONSTRAINT FK_Subscriptions_PlanID FOREIGN KEY (PlanID)
        REFERENCES dbo.tbl_MEMBERSHIP_PLANS (PlanID)
        ON DELETE NO ACTION
        ON UPDATE NO ACTION,
    CONSTRAINT FK_Subscriptions_MemberID FOREIGN KEY (MemberID)
        REFERENCES dbo.tbl_MEMBERS (MemberID)
        ON DELETE NO ACTION
        ON UPDATE NO ACTION,
    CONSTRAINT CK_Subscriptions_DateRange CHECK (EndDate > StartDate),
    CONSTRAINT CK_Subscriptions_PaidAmount CHECK (PaidAmount >= 0.00)
);
GO

-- 2.5 Personal Training Session Bookings (Associative Bridge: MEMBERS <-> TRAINERS)
CREATE TABLE dbo.tbl_SESSION_BOOKINGS (
    BookingID        INT             IDENTITY(1,1) NOT NULL,
    MemberID         INT             NOT NULL,
    TrainerID        INT             NOT NULL,
    BookingDate      DATE            NOT NULL,
    StartTime        TIME(0)         NOT NULL,
    DurationMinutes  TINYINT         NOT NULL
        CONSTRAINT DF_SessionBookings_DurationMinutes DEFAULT (60),
    BookingStatus    NVARCHAR(20)    NOT NULL
        CONSTRAINT DF_SessionBookings_BookingStatus DEFAULT (N'Scheduled'),

    CONSTRAINT PK_SessionBookings PRIMARY KEY CLUSTERED (BookingID),
    CONSTRAINT FK_SessionBookings_MemberID FOREIGN KEY (MemberID)
        REFERENCES dbo.tbl_MEMBERS (MemberID)
        ON DELETE NO ACTION
        ON UPDATE NO ACTION,
    CONSTRAINT FK_SessionBookings_TrainerID FOREIGN KEY (TrainerID)
        REFERENCES dbo.tbl_TRAINERS (TrainerID)
        ON DELETE NO ACTION
        ON UPDATE NO ACTION,
    CONSTRAINT CK_SessionBookings_DurationMinutes CHECK (DurationMinutes IN (30, 45, 60, 90)),
    CONSTRAINT CK_SessionBookings_BookingStatus CHECK (BookingStatus IN (N'Scheduled', N'Completed', N'Cancelled'))
);
GO

/* ============================================================================
   SECTION 3: PHYSICAL INDEXING STRATEGY (FILTERED UNIQUE & PERFORMANCE INDEXES)
   ============================================================================ */

-- 3.1 Filtered Unique Index: Allows multiple NULL emails while enforcing uniqueness on non-NULL values
CREATE UNIQUE NONCLUSTERED INDEX UX_Members_Email_NotNull
    ON dbo.tbl_MEMBERS (Email)
    WHERE Email IS NOT NULL;
GO

-- 3.2 Filtered Unique Index (Stage-2 Specification): Blocks exact-slot trainer double-booking
--     for active sessions while allowing cancelled time slots to be re-booked.
CREATE UNIQUE NONCLUSTERED INDEX UX_Trainer_ActiveSlot
    ON dbo.tbl_SESSION_BOOKINGS (TrainerID, BookingDate, StartTime)
    WHERE BookingStatus <> N'Cancelled';
GO

-- 3.3 Non-Clustered Foreign-Key & Analytical Composite Indexes
CREATE NONCLUSTERED INDEX IX_Subscriptions_MemberID_EndDate
    ON dbo.tbl_SUBSCRIPTIONS (MemberID, EndDate DESC)
    INCLUDE (PlanID, StartDate, PaidAmount);
GO

CREATE NONCLUSTERED INDEX IX_Subscriptions_PlanID_StartDate
    ON dbo.tbl_SUBSCRIPTIONS (PlanID, StartDate)
    INCLUDE (PaidAmount);
GO

CREATE NONCLUSTERED INDEX IX_Bookings_TrainerID_BookingDate
    ON dbo.tbl_SESSION_BOOKINGS (TrainerID, BookingDate, StartTime)
    INCLUDE (DurationMinutes, BookingStatus, MemberID);
GO

CREATE NONCLUSTERED INDEX IX_Bookings_MemberID_BookingDate
    ON dbo.tbl_SESSION_BOOKINGS (MemberID, BookingDate, StartTime)
    INCLUDE (DurationMinutes, BookingStatus, TrainerID);
GO

/* ============================================================================
   SECTION 4: PROCEDURAL INTEGRITY (INTERVAL OVERLAP TRIGGER & BOOKING PROCEDURE)
   ============================================================================ */

-- 4.1 Multi-Row-Safe Trigger: Prevents partial or full interval overlaps [StartDT, EndDT)
--     for both Trainers (Error 50001) and Members (Error 50002).
--     Back-to-back sessions (End1 = Start2) are permitted via strict inequality (< and >).
CREATE TRIGGER dbo.trg_PreventBookingOverlap
ON dbo.tbl_SESSION_BOOKINGS
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- Skip conflict checks if all inserted/updated rows are Cancelled
    IF NOT EXISTS (SELECT 1 FROM inserted WHERE BookingStatus <> N'Cancelled')
        RETURN;

    DECLARE @ConflictType TINYINT = 0;

    ;WITH ActiveInserted AS (
        SELECT
            i.BookingID,
            i.TrainerID,
            i.MemberID,
            DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(0)), i.StartTime), CAST(i.BookingDate AS DATETIME2(0))) AS StartDT,
            DATEADD(MINUTE, CAST(i.DurationMinutes AS INT),
                DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(0)), i.StartTime), CAST(i.BookingDate AS DATETIME2(0)))) AS EndDT
        FROM inserted AS i
        WHERE i.BookingStatus <> N'Cancelled'
    ),
    ActiveExisting AS (
        SELECT
            b.BookingID,
            b.TrainerID,
            b.MemberID,
            DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(0)), b.StartTime), CAST(b.BookingDate AS DATETIME2(0))) AS StartDT,
            DATEADD(MINUTE, CAST(b.DurationMinutes AS INT),
                DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(0)), b.StartTime), CAST(b.BookingDate AS DATETIME2(0)))) AS EndDT
        FROM dbo.tbl_SESSION_BOOKINGS AS b
        WHERE b.BookingStatus <> N'Cancelled'
    )
    SELECT TOP (1)
        @ConflictType = CASE
            WHEN ai.TrainerID = ae.TrainerID THEN 1
            WHEN ai.MemberID  = ae.MemberID  THEN 2
        END
    FROM ActiveInserted AS ai
    INNER JOIN ActiveExisting AS ae
        ON ae.BookingID <> ai.BookingID
       AND (ai.TrainerID = ae.TrainerID OR ai.MemberID = ae.MemberID)
       AND ai.StartDT < ae.EndDT
       AND ai.EndDT   > ae.StartDT
    ORDER BY CASE WHEN ai.TrainerID = ae.TrainerID THEN 1 ELSE 2 END;

    IF @ConflictType = 1
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50001, N'Scheduling Conflict: The selected trainer already has an overlapping active session.', 1;
    END;

    IF @ConflictType = 2
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50002, N'Scheduling Conflict: The selected member already has an overlapping active session.', 1;
    END;
END;
GO

-- 4.2 Transactional Stored Procedure: Enforces membership validity & active trainer employment
--     before inserting a session booking (defers overlap check to Index + Trigger).
CREATE PROCEDURE dbo.sp_BookTrainingSession
    @MemberID         INT,
    @TrainerID        INT,
    @BookingDate      DATE,
    @StartTime        TIME(0),
    @DurationMinutes  TINYINT = 60,
    @NewBookingID     INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- 1. Verify Member exists
    IF NOT EXISTS (SELECT 1 FROM dbo.tbl_MEMBERS WHERE MemberID = @MemberID)
    BEGIN
        THROW 50010, N'Invalid MemberID: Member record does not exist.', 1;
    END;

    -- 2. Verify Trainer exists and is actively employed
    DECLARE @IsEmployed BIT;
    SELECT @IsEmployed = EmploymentStatus
    FROM dbo.tbl_TRAINERS
    WHERE TrainerID = @TrainerID;

    IF @IsEmployed IS NULL
    BEGIN
        THROW 50011, N'Invalid TrainerID: Trainer record does not exist.', 1;
    END;

    IF @IsEmployed = 0
    BEGIN
        THROW 50012, N'Trainer Unavailable: The selected trainer is no longer actively employed.', 1;
    END;

    -- 3. Verify Member holds a valid subscription covering the requested BookingDate
    IF NOT EXISTS (
        SELECT 1
        FROM dbo.tbl_SUBSCRIPTIONS
        WHERE MemberID = @MemberID
          AND @BookingDate BETWEEN StartDate AND EndDate
    )
    BEGIN
        THROW 50013, N'Subscription Invalid: Member does not hold an active subscription covering the requested booking date.', 1;
    END;

    -- 4. Insert Booking (UX_Trainer_ActiveSlot & trg_PreventBookingOverlap enforce conflict rules)
    INSERT INTO dbo.tbl_SESSION_BOOKINGS (
        MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus
    )
    VALUES (
        @MemberID, @TrainerID, @BookingDate, @StartTime, @DurationMinutes, N'Scheduled'
    );

    SET @NewBookingID = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

/* ============================================================================
   SECTION 5: OPERATIONAL SQL VIEWS (DYNAMIC STATUS, WORKLOAD, REVENUE, SCHEDULE)
   ============================================================================ */

-- 5.1 View 1: Dynamic Member Subscription Status & Renewal Alerts (Solves Issue 01)
--     Computes status dynamically against CAST(GETDATE() AS DATE) with zero stored redundancy.
CREATE VIEW dbo.vw_ActiveMemberSubscriptions
AS
WITH RankedContracts AS (
    SELECT
        m.MemberID,
        m.FirstName + N' ' + m.LastName AS MemberFullName,
        m.PhoneNumber,
        m.Email,
        s.SubscriptionID,
        p.PlanName,
        s.StartDate,
        s.EndDate,
        s.PaidAmount,
        CASE
            WHEN s.SubscriptionID IS NULL THEN 1
            ELSE ROW_NUMBER() OVER (
                PARTITION BY m.MemberID
                ORDER BY s.EndDate DESC, s.SubscriptionID DESC
            )
        END AS ContractRank
    FROM dbo.tbl_MEMBERS AS m
    LEFT JOIN dbo.tbl_SUBSCRIPTIONS AS s
        ON m.MemberID = s.MemberID
    LEFT JOIN dbo.tbl_MEMBERSHIP_PLANS AS p
        ON s.PlanID = p.PlanID
)
SELECT
    MemberID,
    MemberFullName,
    PhoneNumber,
    Email,
    SubscriptionID,
    PlanName,
    StartDate,
    EndDate,
    PaidAmount,
    CASE
        WHEN SubscriptionID IS NULL                     THEN N'No Subscription'
        WHEN StartDate > CAST(GETDATE() AS DATE)        THEN N'Upcoming'
        WHEN CAST(GETDATE() AS DATE) BETWEEN StartDate AND EndDate THEN N'Active'
        ELSE N'Expired'
    END AS SubscriptionStatus,
    CASE
        WHEN SubscriptionID IS NULL                     THEN NULL
        WHEN StartDate > CAST(GETDATE() AS DATE)        THEN DATEDIFF(DAY, StartDate, EndDate)
        WHEN EndDate >= CAST(GETDATE() AS DATE)         THEN DATEDIFF(DAY, CAST(GETDATE() AS DATE), EndDate)
        ELSE 0
    END AS DaysRemaining,
    CASE
        WHEN SubscriptionID IS NULL THEN N'Needs Initial Plan'
        WHEN StartDate > CAST(GETDATE() AS DATE) THEN N'Pre-Purchased'
        WHEN CAST(GETDATE() AS DATE) BETWEEN StartDate AND EndDate AND ContractRank > 1 THEN N'Active (Renewal Scheduled)'
        WHEN CAST(GETDATE() AS DATE) BETWEEN StartDate AND EndDate
             AND DATEDIFF(DAY, CAST(GETDATE() AS DATE), EndDate) <= 7 THEN N'Expiring Soon (<=7 Days)'
        WHEN CAST(GETDATE() AS DATE) BETWEEN StartDate AND EndDate THEN N'Valid'
        WHEN EndDate < CAST(GETDATE() AS DATE) AND ContractRank > 1 THEN N'Historical (Renewed)'
        ELSE N'Renewal Required'
    END AS RenewalAlert,
    CAST(CASE WHEN ContractRank = 1 THEN 1 ELSE 0 END AS BIT) AS IsLatestContract
FROM RankedContracts;
GO

-- 5.2 View 2: Trainer Weekly Workload & Completed Session Payouts (Solves Issue 03)
--     Uses locale-independent Monday WeekStartDate calculation regardless of @@DATEFIRST.
CREATE VIEW dbo.vw_TrainerWeeklyWorkload
AS
WITH BookingWeeks AS (
    SELECT
        t.TrainerID,
        t.FirstName + N' ' + t.LastName AS TrainerFullName,
        t.Specialty,
        t.HourlyRate,
        t.EmploymentStatus,
        DATEADD(DAY, -((DATEPART(WEEKDAY, b.BookingDate) + @@DATEFIRST - 2) % 7), b.BookingDate) AS WeekStartDate,
        b.BookingID,
        b.DurationMinutes,
        b.BookingStatus
    FROM dbo.tbl_TRAINERS AS t
    INNER JOIN dbo.tbl_SESSION_BOOKINGS AS b
        ON t.TrainerID = b.TrainerID
)
SELECT
    TrainerID,
    TrainerFullName,
    Specialty,
    HourlyRate,
    EmploymentStatus,
    WeekStartDate,
    DATEADD(DAY, 6, WeekStartDate) AS WeekEndDate,
    COUNT(BookingID) AS TotalBookings,
    SUM(CASE WHEN BookingStatus = N'Completed' THEN 1 ELSE 0 END) AS CompletedSessions,
    SUM(CASE WHEN BookingStatus = N'Scheduled' THEN 1 ELSE 0 END) AS ScheduledSessions,
    SUM(CASE WHEN BookingStatus = N'Cancelled' THEN 1 ELSE 0 END) AS CancelledSessions,
    CAST(
        SUM(CASE WHEN BookingStatus <> N'Cancelled' THEN CAST(DurationMinutes AS DECIMAL(10,2)) ELSE 0.00 END) / 60.0
        AS DECIMAL(10,2)
    ) AS ActiveWorkloadHours,
    CAST(
        SUM(CASE WHEN BookingStatus = N'Completed' THEN (CAST(DurationMinutes AS DECIMAL(10,2)) / 60.0) * HourlyRate ELSE 0.00 END)
        AS DECIMAL(10,2)
    ) AS CompletedPayoutTRY
FROM BookingWeeks
GROUP BY
    TrainerID,
    TrainerFullName,
    Specialty,
    HourlyRate,
    EmploymentStatus,
    WeekStartDate;
GO

-- 5.3 View 3: Monthly Revenue Analysis per Membership Plan (Solves Issue 03)
--     Aggregates historical PaidAmount rather than current FeeAmount for audit accuracy.
CREATE VIEW dbo.vw_MonthlyPlanRevenue
AS
WITH SubMonths AS (
    SELECT
        YEAR(s.StartDate)               AS RevenueYear,
        MONTH(s.StartDate)              AS RevenueMonth,
        CONVERT(CHAR(7), s.StartDate, 120) AS YearMonth,
        p.PlanID,
        p.PlanName,
        p.FeeAmount                     AS CurrentCatalogFee,
        s.SubscriptionID,
        s.PaidAmount
    FROM dbo.tbl_SUBSCRIPTIONS AS s
    INNER JOIN dbo.tbl_MEMBERSHIP_PLANS AS p
        ON s.PlanID = p.PlanID
)
SELECT
    RevenueYear,
    RevenueMonth,
    YearMonth,
    PlanID,
    PlanName,
    CurrentCatalogFee,
    COUNT(SubscriptionID) AS SubscriptionsSold,
    SUM(PaidAmount) AS TotalRevenueTRY,
    CAST(AVG(PaidAmount) AS DECIMAL(10,2)) AS AvgPaidAmountTRY,
    SUM(PaidAmount - CurrentCatalogFee) AS CatalogVarianceTRY
FROM SubMonths
GROUP BY
    RevenueYear,
    RevenueMonth,
    YearMonth,
    PlanID,
    PlanName,
    CurrentCatalogFee;
GO

-- 5.4 View 4: Reception Daily Training Session Schedule (Solves Issue 02 Visibility)
CREATE VIEW dbo.vw_DailySessionSchedule
AS
SELECT
    b.BookingID,
    b.BookingDate,
    b.StartTime,
    DATEADD(MINUTE, CAST(b.DurationMinutes AS INT), b.StartTime) AS EndTime,
    b.DurationMinutes,
    b.BookingStatus,
    t.TrainerID,
    t.FirstName + N' ' + t.LastName AS TrainerFullName,
    t.Specialty,
    m.MemberID,
    m.FirstName + N' ' + m.LastName AS MemberFullName,
    m.PhoneNumber AS MemberPhone,
    CASE
        WHEN EXISTS (
            SELECT 1
            FROM dbo.tbl_SUBSCRIPTIONS AS s
            WHERE s.MemberID = b.MemberID
              AND b.BookingDate BETWEEN s.StartDate AND s.EndDate
        ) THEN N'Valid'
        ELSE N'Expired/None'
    END AS SubscriptionStatusOnDate
FROM dbo.tbl_SESSION_BOOKINGS AS b
INNER JOIN dbo.tbl_TRAINERS AS t
    ON b.TrainerID = t.TrainerID
INNER JOIN dbo.tbl_MEMBERS AS m
    ON b.MemberID = m.MemberID;
GO

/* ============================================================================
   SECTION 6: REALISTIC BORNOVA STUDIO SAMPLE DATA POPULATION
   ============================================================================ */

-- 6.1 Membership Plans (4 Active Catalog Plans + 1 Archived Historical Promo Plan)
INSERT INTO dbo.tbl_MEMBERSHIP_PLANS (PlanName, DurationMonths, FeeAmount, IsActive)
VALUES
    (N'Monthly',           1,  1500.00, 1),  -- PlanID = 1
    (N'Quarterly',         3,  4000.00, 1),  -- PlanID = 2
    (N'Semi-Annual',       6,  7500.00, 1),  -- PlanID = 3
    (N'Annual',           12, 13500.00, 1),  -- PlanID = 4
    (N'Summer Promo 2026', 2,  2600.00, 0);  -- PlanID = 5 (Archived)
GO

-- 6.2 Trainers (4 Active Certified Personal Trainers + 1 Archived Former Trainer)
INSERT INTO dbo.tbl_TRAINERS (FirstName, LastName, Specialty, PhoneNumber, HourlyRate, EmploymentStatus)
VALUES
    (N'Can',   N'Aydın',  N'Strength',     N'+905411110011', 750.00, 1), -- TrainerID = 1
    (N'Elif',  N'Şen',    N'Pilates',      N'+905422220022', 800.00, 1), -- TrainerID = 2
    (N'Burak', N'Yılmaz', N'CrossFit',     N'+905433330033', 850.00, 1), -- TrainerID = 3
    (N'Selin', N'Kara',   N'Mobility',     N'+905444440044', 700.00, 1), -- TrainerID = 4
    (N'Onur',  N'Taş',    N'Conditioning', N'+905455550055', 720.00, 0); -- TrainerID = 5 (Former)
GO

-- 6.3 Studio Members (12 Members — Includes 2 NULL emails & 1 new lead with 0 subscriptions)
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'Ayşe',    N'Demir',  N'+905321110001', N'ayse.demir@mail.com',   '2026-06-01'), -- MemberID = 1
    (N'Mert',    N'Kaya',   N'+905332220002', N'mert.kaya@mail.com',    '2026-09-15'), -- MemberID = 2
    (N'Zeynep',  N'Arslan', N'+905343330003', N'zeynep.arslan@mail.com','2026-07-10'), -- MemberID = 3
    (N'Kerem',   N'Öztürk', N'+905354440004', N'kerem.ozturk@mail.com', '2026-08-05'), -- MemberID = 4
    (N'Derya',   N'Şahin',  N'+905365550005', NULL,                     '2026-09-01'), -- MemberID = 5 (NULL Email #1)
    (N'Barış',   N'Çelik',  N'+905376660006', N'baris.celik@mail.com',  '2026-10-01'), -- MemberID = 6
    (N'İrem',    N'Yıldız', N'+905387770007', N'irem.yildiz@mail.com',  '2026-10-12'), -- MemberID = 7
    (N'Tolga',   N'Koç',    N'+905398880008', NULL,                     '2026-11-01'), -- MemberID = 8 (NULL Email #2)
    (N'Ece',     N'Aksoy',  N'+905309990009', N'ece.aksoy@mail.com',    '2026-11-15'), -- MemberID = 9
    (N'Hakan',   N'Güneş',  N'+905311010010', N'hakan.gunes@mail.com',  '2026-11-20'), -- MemberID = 10
    (N'Melis',   N'Doğan',  N'+905321120011', N'melis.dogan@mail.com',  '2026-12-01'), -- MemberID = 11
    (N'Oğuzhan', N'Kurt',   N'+905331230012', N'oguzhan.kurt@mail.com', '2026-12-10'); -- MemberID = 12 (0 Subscriptions)
GO

-- 6.4 Member Subscriptions (16 Historical, Active, Expiring Soon, & Upcoming Contracts)
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (1,  1, '2026-06-01', '2026-07-01',  1500.00), -- Sub 1: Ayşe (Historical)
    (2,  1, '2026-09-01', '2026-12-01',  3800.00), -- Sub 2: Ayşe (Historical, 200 TRY promo)
    (2,  1, '2026-12-02', '2027-03-02',  4000.00), -- Sub 3: Ayşe (Active)
    (1,  2, '2026-09-15', '2026-10-15',  1500.00), -- Sub 4: Mert (Expired - Renewal Required)
    (5,  3, '2026-07-10', '2026-09-10',  2600.00), -- Sub 5: Zeynep (Archived Promo Plan)
    (3,  3, '2026-09-11', '2027-03-11',  7200.00), -- Sub 6: Zeynep (Active, 300 TRY discount)
    (4,  4, '2026-08-05', '2027-08-05', 13500.00), -- Sub 7: Kerem (Active Annual)
    (2,  5, '2026-09-18', '2026-12-18',  4000.00), -- Sub 8: Derya (Expiring Soon)
    (1,  6, '2026-10-01', '2026-11-01',  1500.00), -- Sub 9: Barış (Historical)
    (1,  6, '2026-11-16', '2026-12-16',  1500.00), -- Sub 10: Barış (Expiring Soon)
    (2,  7, '2026-10-12', '2027-01-12',  4000.00), -- Sub 11: İrem (Active)
    (1,  8, '2026-11-01', '2026-12-01',  1500.00), -- Sub 12: Tolga (Historical)
    (1,  9, '2026-11-15', '2026-12-15',  1500.00), -- Sub 13: Ece (Expiring Soon)
    (3, 10, '2026-11-20', '2027-05-20',  7500.00), -- Sub 14: Hakan (Active)
    (2, 11, '2026-12-01', '2027-03-01',  3900.00), -- Sub 15: Melis (Active, 100 TRY promo)
    (1,  8, '2027-01-01', '2027-02-01',  1500.00); -- Sub 16: Tolga (Upcoming Pre-Purchased)
GO

-- 6.5 Session Bookings (18 Appointments — Completed, Scheduled, Cancelled, Re-booked, Back-to-Back)
INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
VALUES
    -- Historical Sessions
    ( 4, 5, '2026-08-18', '17:00:00', 60, N'Completed'), -- Former Trainer 5 (Onur Taş)
    ( 2, 1, '2026-10-10', '10:00:00', 60, N'Completed'), -- Mert Kaya during active period
    -- Week of 2026-12-07 (Mon Dec 7 - Sun Dec 13)
    ( 1, 1, '2026-12-07', '10:00:00', 60, N'Completed'), -- Can Aydın 10:00-11:00
    ( 3, 1, '2026-12-07', '11:00:00', 60, N'Completed'), -- Back-to-back 11:00-12:00 (Allowed)
    ( 5, 2, '2026-12-07', '10:00:00', 45, N'Cancelled'), -- Cancelled slot for Elif Şen
    ( 7, 2, '2026-12-07', '10:00:00', 45, N'Completed'), -- Re-booked same slot (Allowed by Filtered Index)
    ( 4, 3, '2026-12-08', '18:00:00', 90, N'Completed'),
    ( 6, 4, '2026-12-09', '09:00:00', 45, N'Completed'),
    ( 9, 2, '2026-12-10', '14:00:00', 60, N'Completed'),
    (10, 3, '2026-12-11', '16:00:00', 60, N'Completed'),
    (11, 4, '2026-12-12', '11:00:00', 30, N'Completed'),
    ( 1, 1, '2026-12-12', '15:00:00', 60, N'Cancelled'),
    -- Week of 2026-12-14 (Upcoming Scheduled Week)
    ( 1, 1, '2026-12-14', '10:00:00', 60, N'Scheduled'),
    ( 4, 1, '2026-12-14', '11:00:00', 60, N'Scheduled'), -- Back-to-back
    ( 3, 2, '2026-12-14', '13:00:00', 60, N'Scheduled'),
    ( 6, 3, '2026-12-15', '17:30:00', 90, N'Scheduled'),
    (10, 3, '2026-12-16', '18:00:00', 60, N'Scheduled'),
    (11, 4, '2026-12-17', '10:30:00', 45, N'Scheduled');
GO


-- 6.6 Extended Bornova Studio Roster (268 Additional Members -> Total 280 Members)
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'İbrahim', N'İnan', N'+905328493202', N'ibrahim.inan@icloud.com', '2026-08-11'),
    (N'Umut', N'Güler', N'+905341912714', N'umut.guler@gmail.com', '2026-08-07'),
    (N'Ezgi', N'Genç', N'+905529752218', N'ezgi.genc@gmail.com', '2026-02-08'),
    (N'Halil', N'Şimşek', N'+905528305350', N'halil.simsek@mail.com', '2026-02-03'),
    (N'İlker', N'Tunç', N'+905384141083', N'ilker.tunc@mail.com', '2026-09-21'),
    (N'Tayfun', N'Çakır', N'+905547827246', N'tayfun.cakir@icloud.com', '2026-01-12'),
    (N'Salih', N'Uçar', N'+905374906665', N'salih.ucar@mail.com', '2026-03-05'),
    (N'Hüseyin', N'Özer', N'+905352188163', NULL, '2026-01-26'),
    (N'Arda', N'Işık', N'+905345972660', N'arda.isik@gmail.com', '2026-07-19'),
    (N'Murat', N'Sönmez', N'+905455412159', N'murat.sonmez@outlook.com', '2026-08-01'),
    (N'Ebru', N'Ünal', N'+905356201904', N'ebru.unal@hotmail.com', '2026-03-18'),
    (N'Seda', N'Altun', N'+905513914171', N'seda.altun@gmail.com', '2026-05-17'),
    (N'Yiğit', N'Akın', N'+905532579248', N'yigit.akin@mail.com', '2026-11-11'),
    (N'Işıl', N'Erol', N'+905445606177', N'isil.erol@mail.com', '2026-02-18'),
    (N'Pınar', N'Dağ', N'+905328510912', N'pinar.dag@gmail.com', '2026-05-13'),
    (N'Recep', N'Şimşek', N'+905315311208', N'recep.simsek@mail.com', '2026-01-01'),
    (N'Nehir', N'Şen', N'+905319025922', N'nehir.sen@gmail.com', '2026-06-05'),
    (N'Işıl', N'Yüksel', N'+905382854210', NULL, '2026-04-06'),
    (N'Ebru', N'Çakır', N'+905309782068', N'ebru.cakir@gmail.com', '2026-10-19'),
    (N'Onur', N'Baş', N'+905542838474', N'onur.bas@gmail.com', '2026-09-14'),
    (N'İsmail', N'Arslan', N'+905447353278', N'ismail.arslan@mail.com', '2026-06-20'),
    (N'Ece', N'Aydın', N'+905424558323', N'ece.aydin@mail.com', '2026-10-17'),
    (N'Melis', N'Dalkılıç', N'+905365552778', N'melis.dalkilic@gmail.com', '2026-09-11'),
    (N'Yiğit', N'Gök', N'+905527126543', N'yigit.gok@mail.com', '2026-01-08'),
    (N'Gizem', N'Can', N'+905439535396', N'gizem.can@icloud.com', '2026-05-04'),
    (N'Tuğçe', N'Köse', N'+905388205131', N'tugce.kose@mail.com', '2026-07-24'),
    (N'Aylin', N'Aktaş', N'+905342384045', N'aylin.aktas@mail.com', '2026-10-25'),
    (N'Abdullah', N'Aydın', N'+905318818630', NULL, '2026-06-05'),
    (N'Levent', N'Keskin', N'+905437815568', N'levent.keskin@mail.com', '2026-04-15'),
    (N'Ceren', N'Sönmez', N'+905345070569', N'ceren.sonmez@mail.com', '2026-03-26'),
    (N'Özge', N'Kaya', N'+905354115398', N'ozge.kaya@mail.com', '2026-02-06'),
    (N'Simge', N'Baş', N'+905355967139', N'simge.bas@mail.com', '2026-04-07'),
    (N'Leyla', N'Büyük', N'+905411812905', N'leyla.buyuk@icloud.com', '2026-03-04'),
    (N'Simge', N'İnan', N'+905448944259', N'simge.inan@icloud.com', '2026-10-03'),
    (N'Emine', N'Keskin', N'+905419682236', N'emine.keskin@mail.com', '2026-01-14'),
    (N'Sena', N'Uçar', N'+905368108506', N'sena.ucar@mail.com', '2026-09-25'),
    (N'Yağmur', N'Avcı', N'+905412803266', N'yagmur.avci@gmail.com', '2026-05-26'),
    (N'Tayfun', N'Duman', N'+905419044394', NULL, '2025-12-26'),
    (N'Recep', N'Tekin', N'+905425313067', N'recep.tekin@icloud.com', '2026-08-09'),
    (N'Melis', N'Gül', N'+905413862792', N'melis.gul@icloud.com', '2026-02-22'),
    (N'Burcu', N'Arı', N'+905339163692', N'burcu.ari@gmail.com', '2026-07-25'),
    (N'Oğuz', N'Mutlu', N'+905312584634', N'oguz.mutlu@gmail.com', '2026-04-15'),
    (N'Ezgi', N'Erol', N'+905368759864', N'ezgi.erol@hotmail.com', '2026-04-23'),
    (N'Cemre', N'Ekinci', N'+905517314882', N'cemre.ekinci@outlook.com', '2026-07-01'),
    (N'Zehra', N'Ateş', N'+905557810427', N'zehra.ates@hotmail.com', '2026-04-15'),
    (N'Duygu', N'Yıldız', N'+905351837213', N'duygu.yildiz@outlook.com', '2026-04-24'),
    (N'İbrahim', N'Avcı', N'+905311271212', N'ibrahim.avci@hotmail.com', '2026-03-28'),
    (N'Osman', N'Koç', N'+905415753947', NULL, '2026-03-07'),
    (N'Ece', N'Erol', N'+905348875740', N'ece.erol@icloud.com', '2026-01-01'),
    (N'Ali', N'Genç', N'+905353739402', N'ali.genc@outlook.com', '2026-03-07');
GO
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'Ömer', N'Kaplan', N'+905436067055', N'omer.kaplan@outlook.com', '2026-02-04'),
    (N'Ömer', N'Büyük', N'+905375794158', N'omer.buyuk@mail.com', '2026-01-09'),
    (N'Özlem', N'Çoban', N'+905445493575', N'ozlem.coban@hotmail.com', '2026-06-01'),
    (N'Ege', N'Korkmaz', N'+905365002207', N'ege.korkmaz@mail.com', '2026-07-12'),
    (N'Burak', N'Taş', N'+905371088760', N'burak.tas@icloud.com', '2026-01-02'),
    (N'Hatice', N'Türk', N'+905541887091', N'hatice.turk@icloud.com', '2026-08-18'),
    (N'Kaan', N'Sezer', N'+905539541580', N'kaan.sezer@hotmail.com', '2026-03-05'),
    (N'Leyla', N'Ünal', N'+905525932557', NULL, '2026-10-02'),
    (N'Defne', N'Avcı', N'+905376433654', N'defne.avci@mail.com', '2026-02-25'),
    (N'Cem', N'Demir', N'+905326488148', N'cem.demir@icloud.com', '2026-01-30'),
    (N'Esra', N'Arslan', N'+905374038945', N'esra.arslan@icloud.com', '2026-02-27'),
    (N'Cemre', N'Altun', N'+905421039099', N'cemre.altun@mail.com', '2026-03-22'),
    (N'Zehra', N'Tekin', N'+905524337327', N'zehra.tekin@mail.com', '2026-03-16'),
    (N'Tuğçe', N'Baş', N'+905368678729', N'tugce.bas@gmail.com', '2026-07-01'),
    (N'Duygu', N'Özcan', N'+905376802626', N'duygu.ozcan@outlook.com', '2026-09-09'),
    (N'Begüm', N'Tunç', N'+905332814635', N'begum.tunc@gmail.com', '2026-09-07'),
    (N'Didem', N'Şahin', N'+905304479757', N'didem.sahin@mail.com', '2026-03-10'),
    (N'Erkan', N'Vural', N'+905381817848', NULL, '2026-04-11'),
    (N'Cem', N'Erdem', N'+905445673398', N'cem.erdem@hotmail.com', '2026-10-14'),
    (N'Volkan', N'Kahraman', N'+905378694721', N'volkan.kahraman@mail.com', '2026-06-30'),
    (N'Ceren', N'Bal', N'+905512112153', N'ceren.bal@outlook.com', '2026-07-25'),
    (N'Mahmut', N'Kurt', N'+905304388004', N'mahmut.kurt@mail.com', '2026-03-24'),
    (N'Nazlı', N'Kara', N'+905349241492', N'nazli.kara@mail.com', '2026-04-05'),
    (N'Okan', N'Polat', N'+905399968366', N'okan.polat@mail.com', '2026-04-10'),
    (N'Deniz', N'Altun', N'+905319755426', N'deniz.altun@mail.com', '2026-06-25'),
    (N'Oğuz', N'Doğan', N'+905551699785', N'oguz.dogan@outlook.com', '2026-08-15'),
    (N'Osman', N'Yalçın', N'+905439810153', N'osman.yalcin@outlook.com', '2026-04-19'),
    (N'Leyla', N'Vural', N'+905335842458', NULL, '2026-07-24'),
    (N'Ayşe', N'Türk', N'+905324383989', N'ayse.turk@outlook.com', '2026-07-27'),
    (N'Esra', N'Aydoğan', N'+905394826704', N'esra.aydogan@mail.com', '2026-09-18'),
    (N'Fatma', N'Özdemir', N'+905544228164', N'fatma.ozdemir@icloud.com', '2026-10-13'),
    (N'Cansu', N'Taş', N'+905342142776', N'cansu.tas@gmail.com', '2026-09-25'),
    (N'Salih', N'Gök', N'+905397054816', N'salih.gok@hotmail.com', '2026-12-03'),
    (N'Kübra', N'Işık', N'+905323603754', N'kubra.isik@icloud.com', '2026-06-23'),
    (N'Duygu', N'Mutlu', N'+905359433836', N'duygu.mutlu@icloud.com', '2026-05-18'),
    (N'Şeyma', N'Dağ', N'+905353228459', N'seyma.dag@gmail.com', '2026-04-23'),
    (N'Eren', N'Kılıç', N'+905383296651', N'eren.kilic@icloud.com', '2026-06-25'),
    (N'Serkan', N'Özkan', N'+905322075708', NULL, '2026-06-13'),
    (N'Levent', N'Genç', N'+905331103132', N'levent.genc@gmail.com', '2026-10-16'),
    (N'Tuğba', N'Çakır', N'+905445061619', N'tugba.cakir@icloud.com', '2026-08-23'),
    (N'Ege', N'Tunç', N'+905435333595', N'ege.tunc@gmail.com', '2026-08-28'),
    (N'Elif', N'Can', N'+905519612459', N'elif.can@gmail.com', '2026-11-02'),
    (N'Levent', N'Gül', N'+905528656380', N'levent.gul@mail.com', '2026-05-26'),
    (N'Arda', N'Yıldız', N'+905411591692', N'arda.yildiz@gmail.com', '2026-01-11'),
    (N'Kaan', N'Çelik', N'+905329567729', N'kaan.celik@gmail.com', '2026-08-31'),
    (N'Simge', N'Sağlam', N'+905305151143', N'simge.saglam@hotmail.com', '2026-10-21'),
    (N'Sena', N'Karaca', N'+905316121599', N'sena.karaca@mail.com', '2026-07-21'),
    (N'Mustafa', N'Özkan', N'+905341012220', NULL, '2026-01-18'),
    (N'Simge', N'Kurt', N'+905342317425', N'simge.kurt@hotmail.com', '2026-07-27'),
    (N'Erkan', N'Erdoğan', N'+905394388704', N'erkan.erdogan@gmail.com', '2026-04-09');
GO
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'Özlem', N'Yılmaz', N'+905423104237', N'ozlem.yilmaz@mail.com', '2026-08-31'),
    (N'Aslı', N'Bayrak', N'+905309711917', N'asli.bayrak@gmail.com', '2026-10-14'),
    (N'Simge', N'Öztürk', N'+905536949452', N'simge.ozturk@icloud.com', '2026-09-23'),
    (N'Mustafa', N'Çetin', N'+905538245034', N'mustafa.cetin@hotmail.com', '2026-10-15'),
    (N'Leyla', N'Aksoy', N'+905373048492', N'leyla.aksoy@hotmail.com', '2026-10-06'),
    (N'Işıl', N'Çoban', N'+905319959974', N'isil.coban@icloud.com', '2026-06-19'),
    (N'Mahmut', N'Taş', N'+905521995743', N'mahmut.tas@icloud.com', '2026-10-16'),
    (N'Selin', N'Sarı', N'+905528565161', NULL, '2026-09-07'),
    (N'Alper', N'Türk', N'+905321121141', N'alper.turk@hotmail.com', '2026-11-05'),
    (N'Mehmet', N'Avcı', N'+905334802636', N'mehmet.avci@outlook.com', '2026-01-25'),
    (N'Yaren', N'Çoban', N'+905371496818', N'yaren.coban@outlook.com', '2026-08-13'),
    (N'Lale', N'Çalışkan', N'+905414538224', N'lale.caliskan@icloud.com', '2026-08-03'),
    (N'Enes', N'Kurt', N'+905452683326', N'enes.kurt@outlook.com', '2026-09-27'),
    (N'Volkan', N'Erdem', N'+905316551623', N'volkan.erdem@hotmail.com', '2026-03-24'),
    (N'Ramazan', N'Erdoğan', N'+905541655468', N'ramazan.erdogan@outlook.com', '2026-01-28'),
    (N'Nisa', N'Avcı', N'+905532902009', N'nisa.avci@hotmail.com', '2026-04-17'),
    (N'Eren', N'Özcan', N'+905356439487', N'eren.ozcan@mail.com', '2026-02-05'),
    (N'Nisa', N'Vural', N'+905381001953', NULL, '2026-02-18'),
    (N'Osman', N'Koç', N'+905396434340', N'osman.koc@outlook.com', '2026-07-01'),
    (N'Fatih', N'Gök', N'+905383469046', N'fatih.gok@mail.com', '2026-05-16'),
    (N'Orhan', N'Yavuz', N'+905389073946', N'orhan.yavuz@mail.com', '2026-04-27'),
    (N'Selçuk', N'Demir', N'+905458860765', N'selcuk.demir@hotmail.com', '2026-04-12'),
    (N'Tarik', N'Işık', N'+905333740605', N'tarik.isik@outlook.com', '2026-02-04'),
    (N'Emine', N'Ünal', N'+905342283698', N'emine.unal@mail.com', '2026-03-10'),
    (N'Sena', N'Yalçın', N'+905366007908', N'sena.yalcin@outlook.com', '2026-04-12'),
    (N'Şeyma', N'Yüksel', N'+905329292965', N'seyma.yuksel@icloud.com', '2026-03-07'),
    (N'Ayşe', N'Yıldız', N'+905306896557', N'ayse.yildiz@outlook.com', '2026-07-28'),
    (N'Defne', N'Çetin', N'+905391118013', NULL, '2026-02-06'),
    (N'Nazlı', N'Uçar', N'+905366366147', N'nazli.ucar@gmail.com', '2026-05-24'),
    (N'Özge', N'Aktaş', N'+905381092251', N'ozge.aktas@mail.com', '2026-12-14'),
    (N'Defne', N'Çetin', N'+905544542450', N'defne.cetin@mail.com', '2026-09-05'),
    (N'Enes', N'İnan', N'+905413856569', N'enes.inan@gmail.com', '2026-07-10'),
    (N'Yiğit', N'Korkmaz', N'+905419782325', N'yigit.korkmaz@gmail.com', '2026-06-30'),
    (N'Büşra', N'Yavuz', N'+905369575032', N'busra.yavuz@icloud.com', '2026-03-19'),
    (N'Gökhan', N'Sağlam', N'+905331669167', N'gokhan.saglam@gmail.com', '2026-07-09'),
    (N'Ezgi', N'Özer', N'+905374620305', N'ezgi.ozer@icloud.com', '2026-01-15'),
    (N'Doruk', N'Bal', N'+905415987144', N'doruk.bal@gmail.com', '2026-03-24'),
    (N'Ali', N'Korkmaz', N'+905559573201', NULL, '2026-04-26'),
    (N'Orhan', N'Yıldız', N'+905421902650', N'orhan.yildiz@outlook.com', '2026-04-25'),
    (N'Alp', N'Uslu', N'+905396834034', N'alp.uslu@gmail.com', '2026-03-10'),
    (N'Ayşe', N'Keskin', N'+905335739338', N'ayse.keskin@icloud.com', '2026-08-11'),
    (N'Melis', N'Yavuz', N'+905556058642', N'melis.yavuz@hotmail.com', '2026-03-10'),
    (N'Onur', N'Genç', N'+905516338498', N'onur.genc@mail.com', '2026-10-15'),
    (N'Hilal', N'Bulut', N'+905455101256', N'hilal.bulut@mail.com', '2026-06-19'),
    (N'Yiğit', N'İnan', N'+905384221573', N'yigit.inan@gmail.com', '2026-10-04'),
    (N'Nisa', N'Tunç', N'+905329940226', N'nisa.tunc@outlook.com', '2026-01-13'),
    (N'Simge', N'Uslu', N'+905314589485', N'simge.uslu@outlook.com', '2026-03-08'),
    (N'Recep', N'Şen', N'+905382714454', NULL, '2026-09-05'),
    (N'Hasan', N'Vural', N'+905395876799', N'hasan.vural@outlook.com', '2026-01-26'),
    (N'Begüm', N'Çoban', N'+905514754258', N'begum.coban@icloud.com', '2026-05-29');
GO
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'Ezgi', N'Çelik', N'+905436261010', N'ezgi.celik@mail.com', '2026-08-04'),
    (N'Furkan', N'Uçar', N'+905426540759', N'furkan.ucar@mail.com', '2026-07-20'),
    (N'Melis', N'Ünal', N'+905398927318', N'melis.unal@gmail.com', '2026-06-22'),
    (N'Aylin', N'Öztürk', N'+905345626703', N'aylin.ozturk@icloud.com', '2026-01-25'),
    (N'Nur', N'Aslan', N'+905514062035', N'nur.aslan@outlook.com', '2026-01-05'),
    (N'Bora', N'Bulut', N'+905369511643', N'bora.bulut@hotmail.com', '2026-02-25'),
    (N'Işıl', N'Özcan', N'+905435469243', N'isil.ozcan@outlook.com', '2026-04-03'),
    (N'Şeyma', N'Köse', N'+905451347229', NULL, '2026-03-15'),
    (N'Nisa', N'Güven', N'+905534617325', N'nisa.guven@icloud.com', '2026-04-29'),
    (N'Tuncay', N'Uçar', N'+905389284125', N'tuncay.ucar@icloud.com', '2026-11-08'),
    (N'Furkan', N'Kılıç', N'+905537473461', N'furkan.kilic@icloud.com', '2026-07-24'),
    (N'Enes', N'Koç', N'+905527604535', N'enes.koc@icloud.com', '2026-08-09'),
    (N'Gökhan', N'Acar', N'+905435063413', N'gokhan.acar@hotmail.com', '2026-02-13'),
    (N'Ece', N'Uçar', N'+905312457534', N'ece.ucar@hotmail.com', '2025-12-31'),
    (N'Begüm', N'Şen', N'+905357328984', N'begum.sen@gmail.com', '2026-06-20'),
    (N'Murat', N'Kurt', N'+905526820514', N'murat.kurt@hotmail.com', '2026-04-05'),
    (N'Orhan', N'Çetin', N'+905558111845', N'orhan.cetin@outlook.com', '2026-10-04'),
    (N'Duygu', N'Kaya', N'+905363441641', NULL, '2026-08-24'),
    (N'Tuğçe', N'Erdoğan', N'+905539166038', N'tugce.erdogan@hotmail.com', '2026-06-06'),
    (N'Arda', N'Yalçın', N'+905448015997', N'arda.yalcin@icloud.com', '2026-08-25'),
    (N'Yiğit', N'Korkmaz', N'+905535926928', N'yigit.korkmaz@hotmail.com', '2026-10-05'),
    (N'Tuncay', N'Yavuz', N'+905445885581', N'tuncay.yavuz@gmail.com', '2026-02-04'),
    (N'Başak', N'Arı', N'+905321078809', N'basak.ari@outlook.com', '2026-01-27'),
    (N'Mehmet', N'Aksoy', N'+905417407907', N'mehmet.aksoy@mail.com', '2026-03-07'),
    (N'Levent', N'Özer', N'+905351797027', N'levent.ozer@mail.com', '2026-04-02'),
    (N'Süleyman', N'Sarı', N'+905326646489', N'suleyman.sari@gmail.com', '2026-08-06'),
    (N'Berk', N'Şahin', N'+905432898318', N'berk.sahin@hotmail.com', '2026-05-21'),
    (N'Alp', N'Dalkılıç', N'+905528410175', NULL, '2026-09-08'),
    (N'Volkan', N'Tekin', N'+905346940700', N'volkan.tekin@mail.com', '2026-02-06'),
    (N'Alp', N'Altun', N'+905547119975', N'alp.altun@hotmail.com', '2026-04-14'),
    (N'Gamze', N'Arı', N'+905445721968', N'gamze.ari@hotmail.com', '2026-01-20'),
    (N'Ayşe', N'Gül', N'+905319166946', N'ayse.gul@gmail.com', '2026-08-29'),
    (N'Melis', N'Çakır', N'+905315096627', N'melis.cakir@hotmail.com', '2026-07-03'),
    (N'Nur', N'Genç', N'+905447867622', N'nur.genc@mail.com', '2026-10-21'),
    (N'Uğur', N'Kaplan', N'+905519714535', N'ugur.kaplan@icloud.com', '2026-03-09'),
    (N'Bora', N'Vural', N'+905554285109', N'bora.vural@icloud.com', '2026-09-01'),
    (N'Pınar', N'Çelik', N'+905363119404', N'pinar.celik@icloud.com', '2026-02-28'),
    (N'Nehir', N'Korkmaz', N'+905359102432', NULL, '2026-09-29'),
    (N'Özge', N'Kaya', N'+905377832033', N'ozge.kaya@outlook.com', '2026-07-28'),
    (N'Halil', N'Çoban', N'+905544311350', N'halil.coban@hotmail.com', '2026-03-10'),
    (N'Furkan', N'Kara', N'+905448913814', N'furkan.kara@hotmail.com', '2026-05-22'),
    (N'İbrahim', N'Tekin', N'+905541649488', N'ibrahim.tekin@icloud.com', '2026-08-28'),
    (N'Cem', N'Yılmaz', N'+905301516645', N'cem.yilmaz@outlook.com', '2026-07-28'),
    (N'Halil', N'Doğan', N'+905387448538', N'halil.dogan@mail.com', '2026-10-11'),
    (N'Zehra', N'Toprak', N'+905414348242', N'zehra.toprak@hotmail.com', '2026-04-26'),
    (N'Elif', N'Öztürk', N'+905388927763', N'elif.ozturk@mail.com', '2026-04-01'),
    (N'Ege', N'Yılmaz', N'+905433515189', N'ege.yilmaz@mail.com', '2026-09-01'),
    (N'Nazlı', N'Kara', N'+905552060984', NULL, '2026-02-27'),
    (N'Bora', N'Bayrak', N'+905455378003', N'bora.bayrak@icloud.com', '2026-06-01'),
    (N'Ece', N'Bulut', N'+905526019971', N'ece.bulut@mail.com', '2026-02-09');
GO
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'Ahmet', N'Kara', N'+905309573849', N'ahmet.kara@outlook.com', '2026-09-29'),
    (N'Simge', N'Dalkılıç', N'+905323317443', N'simge.dalkilic@outlook.com', '2026-06-05'),
    (N'Nehir', N'Yalçın', N'+905399846935', N'nehir.yalcin@hotmail.com', '2026-04-02'),
    (N'Özlem', N'Erdem', N'+905458092833', N'ozlem.erdem@gmail.com', '2026-10-15'),
    (N'Yusuf', N'Kılıç', N'+905432064221', N'yusuf.kilic@mail.com', '2026-05-30'),
    (N'Halil', N'Güler', N'+905452334908', N'halil.guler@outlook.com', '2026-06-26'),
    (N'Fatma', N'Bozkurt', N'+905399510990', N'fatma.bozkurt@outlook.com', '2026-06-21'),
    (N'Volkan', N'Özdemir', N'+905515414711', NULL, '2026-07-05'),
    (N'Sinan', N'Kaya', N'+905537995922', N'sinan.kaya@icloud.com', '2026-08-16'),
    (N'Gizem', N'Sarı', N'+905346635451', N'gizem.sari@icloud.com', '2026-06-02'),
    (N'Ahmet', N'Uslu', N'+905544671467', N'ahmet.uslu@outlook.com', '2025-12-27'),
    (N'Mahmut', N'Taş', N'+905392152615', N'mahmut.tas@gmail.com', '2026-04-29'),
    (N'Hilal', N'Çakır', N'+905398450975', N'hilal.cakir@hotmail.com', '2026-09-13'),
    (N'Kuzey', N'Uslu', N'+905454308519', N'kuzey.uslu@mail.com', '2026-09-17'),
    (N'Hande', N'Özgür', N'+905523065237', N'hande.ozgur@hotmail.com', '2026-08-08'),
    (N'Cansu', N'Aydoğan', N'+905354644602', N'cansu.aydogan@mail.com', '2026-03-12'),
    (N'Onur', N'Yavuz', N'+905313162940', N'onur.yavuz@icloud.com', '2026-09-22'),
    (N'İbrahim', N'Kahraman', N'+905383007778', NULL, '2026-03-11'),
    (N'Alp', N'Sağlam', N'+905549654576', N'alp.saglam@hotmail.com', '2026-10-27'),
    (N'Ömer', N'Aslan', N'+905551974210', N'omer.aslan@outlook.com', '2026-01-18'),
    (N'Tuğba', N'Şimşek', N'+905527405950', N'tugba.simsek@gmail.com', '2026-06-15'),
    (N'Bora', N'Yavuz', N'+905523370064', N'bora.yavuz@gmail.com', '2026-05-27'),
    (N'Yağmur', N'Çakır', N'+905513859581', N'yagmur.cakir@gmail.com', '2026-06-21'),
    (N'Doruk', N'Toprak', N'+905365189199', N'doruk.toprak@outlook.com', '2026-07-14'),
    (N'Alper', N'Arslan', N'+905329643301', N'alper.arslan@gmail.com', '2026-03-04'),
    (N'Yasemin', N'Vural', N'+905435920897', N'yasemin.vural@gmail.com', '2026-02-18'),
    (N'Doruk', N'Özgür', N'+905387880502', N'doruk.ozgur@gmail.com', '2026-01-13'),
    (N'Nisa', N'Tunç', N'+905538330690', NULL, '2026-09-25'),
    (N'Mahmut', N'Duman', N'+905319947050', N'mahmut.duman@mail.com', '2026-07-20'),
    (N'Özge', N'Avcı', N'+905347906073', N'ozge.avci@hotmail.com', '2026-01-24'),
    (N'Fatih', N'Köse', N'+905374117275', N'fatih.kose@hotmail.com', '2026-09-05'),
    (N'Burak', N'Kahraman', N'+905429143413', N'burak.kahraman@mail.com', '2026-03-04'),
    (N'Batuhan', N'Erdoğan', N'+905514390366', N'batuhan.erdogan@outlook.com', '2026-05-29'),
    (N'Ahmet', N'Ekinci', N'+905342289938', N'ahmet.ekinci@icloud.com', '2026-05-24'),
    (N'Doruk', N'Yalçın', N'+905428013738', N'doruk.yalcin@gmail.com', '2026-11-10'),
    (N'Hilal', N'Acar', N'+905336933489', N'hilal.acar@outlook.com', '2026-09-10'),
    (N'Çağla', N'Ateş', N'+905365547659', N'cagla.ates@icloud.com', '2026-03-26'),
    (N'Fatih', N'Turan', N'+905385540699', NULL, '2026-01-05'),
    (N'İlker', N'Akın', N'+905547025322', N'ilker.akin@mail.com', '2026-03-31'),
    (N'Berna', N'Doğan', N'+905398630882', N'berna.dogan@gmail.com', '2026-08-09'),
    (N'Esra', N'Taş', N'+905348042641', N'esra.tas@icloud.com', '2026-07-28'),
    (N'Erkan', N'Öztürk', N'+905456531694', N'erkan.ozturk@gmail.com', '2026-10-12'),
    (N'Bora', N'Bozkurt', N'+905433898846', N'bora.bozkurt@mail.com', '2025-12-27'),
    (N'Tayfun', N'Kurt', N'+905553480607', N'tayfun.kurt@mail.com', '2026-09-22'),
    (N'Kübra', N'Duman', N'+905455158636', N'kubra.duman@mail.com', '2026-09-10'),
    (N'Ramazan', N'Bayrak', N'+905452423387', N'ramazan.bayrak@outlook.com', '2026-09-21'),
    (N'Emre', N'Çetin', N'+905328853449', N'emre.cetin@hotmail.com', '2026-01-07'),
    (N'Ezgi', N'Keskin', N'+905446958949', NULL, '2026-11-11'),
    (N'Uğur', N'Yalçın', N'+905441921443', N'ugur.yalcin@outlook.com', '2026-09-13'),
    (N'Bora', N'Aydın', N'+905375776875', N'bora.aydin@mail.com', '2026-01-27');
GO
INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email, RegistrationDate)
VALUES
    (N'Dilan', N'Karahan', N'+905416479300', N'dilan.karahan@mail.com', '2026-11-07'),
    (N'İrem', N'Uçar', N'+905361414627', N'irem.ucar@outlook.com', '2026-12-02'),
    (N'Süleyman', N'Özdemir', N'+905542273718', N'suleyman.ozdemir@hotmail.com', '2026-12-20'),
    (N'Şeyma', N'Erdoğan', N'+905431214107', N'seyma.erdogan@hotmail.com', '2026-12-19'),
    (N'Ege', N'Polat', N'+905374025524', N'ege.polat@hotmail.com', '2026-12-14'),
    (N'İrem', N'Kahraman', N'+905369752759', N'irem.kahraman@hotmail.com', '2026-12-11'),
    (N'Esra', N'Şahin', N'+905376176117', N'esra.sahin@icloud.com', '2026-12-14'),
    (N'Cansu', N'Kaya', N'+905372459911', NULL, '2026-12-14'),
    (N'Arda', N'Dağ', N'+905368422670', N'arda.dag@gmail.com', '2026-12-14'),
    (N'Hatice', N'Doğan', N'+905546305825', N'hatice.dogan@mail.com', '2026-12-14'),
    (N'Emine', N'Bayrak', N'+905438918611', N'emine.bayrak@gmail.com', '2026-12-12'),
    (N'Mahmut', N'Köse', N'+905447587894', N'mahmut.kose@icloud.com', '2026-12-21'),
    (N'Berna', N'Kara', N'+905521105860', N'berna.kara@outlook.com', '2026-12-11'),
    (N'Tuğba', N'Bozkurt', N'+905382147633', N'tugba.bozkurt@outlook.com', '2026-12-17'),
    (N'Ahmet', N'Öztürk', N'+905394429603', N'ahmet.ozturk@icloud.com', '2026-12-17'),
    (N'Tuğçe', N'Kocaman', N'+905424327577', N'tugce.kocaman@icloud.com', '2026-12-13'),
    (N'Gökhan', N'Sağlam', N'+905388106740', N'gokhan.saglam@hotmail.com', '2026-12-16'),
    (N'Salih', N'Korkmaz', N'+905431833012', NULL, '2026-12-15');
GO

-- 6.7 Extended Member Subscriptions (329 Contracts Across 2026-2027)
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (1, 13, '2026-08-11', '2026-09-11', 1400.00),
    (2, 13, '2026-09-27', '2026-12-27', 3800.00),
    (1, 14, '2026-11-26', '2026-12-26', 1250.00),
    (2, 15, '2026-06-16', '2026-09-16', 3750.00),
    (2, 15, '2026-09-22', '2026-12-22', 3900.00),
    (1, 16, '2026-10-08', '2026-11-08', 1300.00),
    (1, 16, '2026-11-27', '2026-12-27', 1500.00),
    (1, 17, '2026-11-28', '2026-12-28', 1200.00),
    (1, 18, '2026-11-23', '2026-12-23', 1500.00),
    (1, 19, '2026-11-26', '2026-12-26', 1500.00),
    (2, 20, '2026-09-22', '2026-12-22', 3850.00),
    (5, 21, '2026-07-19', '2026-09-19', 2600.00),
    (2, 21, '2026-09-22', '2026-12-22', 4000.00),
    (1, 22, '2026-11-26', '2026-12-26', 1500.00),
    (2, 23, '2026-03-18', '2026-06-18', 3750.00),
    (3, 23, '2026-06-28', '2026-12-28', 7500.00),
    (1, 24, '2026-11-28', '2026-12-28', 1500.00),
    (1, 25, '2026-11-27', '2026-12-27', 1500.00),
    (3, 26, '2026-06-22', '2026-12-22', 7500.00),
    (3, 27, '2026-06-23', '2026-12-23', 7500.00),
    (1, 28, '2026-10-19', '2026-11-19', 1500.00),
    (1, 28, '2026-11-26', '2026-12-26', 1200.00),
    (2, 29, '2026-06-05', '2026-09-05', 4000.00),
    (2, 29, '2026-09-24', '2026-12-24', 4000.00),
    (1, 30, '2026-11-25', '2026-12-25', 1500.00),
    (1, 31, '2026-12-17', '2027-01-17', 1500.00),
    (1, 32, '2026-10-12', '2026-11-12', 1500.00),
    (2, 32, '2026-11-21', '2027-02-21', 4000.00),
    (2, 33, '2026-06-20', '2026-09-20', 4000.00),
    (4, 33, '2026-10-10', '2027-10-10', 13500.00),
    (4, 34, '2026-11-30', '2027-11-30', 13500.00),
    (1, 35, '2026-12-03', '2027-01-03', 1500.00),
    (4, 36, '2026-01-08', '2027-01-08', 13500.00),
    (1, 37, '2026-12-15', '2027-01-15', 1500.00),
    (4, 38, '2026-08-04', '2027-08-04', 13500.00),
    (3, 39, '2026-10-25', '2027-04-25', 7500.00),
    (2, 40, '2026-10-08', '2027-01-08', 4000.00),
    (1, 41, '2026-10-26', '2026-11-26', 1500.00),
    (1, 41, '2026-12-07', '2027-01-07', 1500.00),
    (4, 42, '2026-05-04', '2027-05-04', 13500.00),
    (2, 43, '2026-11-21', '2027-02-21', 3850.00),
    (2, 44, '2026-04-07', '2026-07-07', 4000.00),
    (3, 44, '2026-07-20', '2027-01-20', 7500.00),
    (1, 45, '2026-10-03', '2026-11-03', 1500.00),
    (2, 45, '2026-11-22', '2027-02-22', 4000.00),
    (5, 46, '2026-10-14', '2026-12-14', 2600.00),
    (2, 46, '2026-12-17', '2027-03-17', 4000.00),
    (2, 47, '2026-08-10', '2026-11-10', 4000.00),
    (2, 47, '2026-11-14', '2027-02-14', 4000.00),
    (1, 48, '2026-10-17', '2026-11-17', 1500.00),
    (2, 48, '2026-11-23', '2027-02-23', 4000.00),
    (3, 49, '2026-08-14', '2027-02-14', 7200.00),
    (1, 50, '2026-09-30', '2026-10-30', 1400.00),
    (3, 50, '2026-11-10', '2027-05-10', 7500.00),
    (1, 51, '2026-11-05', '2026-12-05', 1500.00),
    (3, 51, '2026-12-16', '2027-06-16', 7350.00),
    (1, 52, '2026-12-07', '2027-01-07', 1500.00),
    (2, 53, '2026-07-25', '2026-10-25', 4000.00),
    (2, 53, '2026-11-03', '2027-02-03', 4000.00),
    (1, 54, '2026-12-19', '2027-01-19', 1500.00);
GO
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (4, 55, '2026-04-23', '2027-04-23', 13500.00),
    (2, 56, '2026-11-14', '2027-02-14', 4000.00),
    (4, 57, '2026-04-15', '2027-04-15', 13500.00),
    (2, 58, '2026-10-19', '2027-01-19', 3900.00),
    (2, 59, '2026-11-16', '2027-02-16', 4000.00),
    (3, 60, '2026-12-10', '2027-06-10', 7500.00),
    (2, 61, '2026-08-06', '2026-11-06', 4000.00),
    (3, 61, '2026-11-12', '2027-05-12', 7500.00),
    (1, 62, '2026-12-10', '2027-01-10', 1500.00),
    (4, 63, '2026-02-04', '2027-02-04', 13500.00),
    (1, 64, '2026-10-26', '2026-11-26', 1500.00),
    (1, 64, '2026-12-13', '2027-01-13', 1500.00),
    (4, 65, '2026-09-02', '2027-09-02', 13250.00),
    (1, 66, '2026-12-11', '2027-01-11', 1500.00),
    (2, 67, '2026-08-11', '2026-11-11', 3500.00),
    (2, 67, '2026-11-16', '2027-02-16', 4000.00),
    (5, 68, '2026-10-11', '2026-12-11', 2600.00),
    (1, 68, '2026-12-20', '2027-01-20', 1500.00),
    (3, 69, '2026-08-31', '2027-02-28', 7500.00),
    (5, 70, '2026-10-02', '2026-12-02', 2600.00),
    (1, 70, '2026-12-10', '2027-01-10', 1500.00),
    (2, 71, '2026-11-07', '2027-02-07', 4000.00),
    (2, 72, '2026-11-15', '2027-02-15', 3700.00),
    (1, 73, '2026-12-03', '2027-01-03', 1500.00),
    (3, 74, '2026-07-31', '2027-01-31', 7500.00),
    (3, 75, '2026-08-12', '2027-02-12', 7500.00),
    (3, 76, '2026-09-01', '2027-03-01', 7500.00),
    (1, 77, '2026-09-27', '2026-10-27', 1500.00),
    (2, 77, '2026-11-16', '2027-02-16', 4000.00),
    (3, 78, '2026-09-07', '2027-03-07', 7500.00),
    (2, 79, '2026-11-09', '2027-02-09', 4000.00),
    (1, 80, '2026-06-14', '2026-07-14', 1500.00),
    (3, 80, '2026-07-16', '2027-01-16', 7000.00),
    (3, 81, '2026-10-21', '2027-04-21', 7500.00),
    (5, 82, '2026-09-16', '2026-11-16', 2600.00),
    (3, 82, '2026-11-18', '2027-05-18', 7500.00),
    (3, 83, '2026-07-25', '2027-01-25', 7500.00),
    (2, 84, '2026-12-17', '2027-03-17', 3900.00),
    (2, 85, '2026-06-22', '2026-09-22', 4000.00),
    (2, 85, '2026-10-12', '2027-01-12', 4000.00),
    (1, 86, '2026-12-02', '2027-01-02', 1500.00),
    (1, 87, '2026-10-26', '2026-11-26', 1500.00),
    (1, 87, '2026-12-10', '2027-01-10', 1500.00),
    (4, 88, '2026-08-15', '2027-08-15', 13500.00),
    (2, 89, '2026-11-23', '2027-02-23', 3750.00),
    (3, 90, '2026-07-24', '2027-01-24', 7500.00),
    (3, 91, '2026-09-09', '2027-03-09', 7500.00),
    (1, 92, '2026-09-18', '2026-10-18', 1500.00),
    (2, 92, '2026-11-07', '2027-02-07', 4000.00),
    (5, 93, '2026-10-14', '2026-12-14', 2600.00),
    (2, 93, '2026-12-19', '2027-03-19', 3750.00),
    (2, 94, '2026-10-05', '2027-01-05', 4000.00),
    (1, 95, '2026-12-03', '2027-01-03', 1500.00),
    (2, 96, '2026-06-23', '2026-09-23', 3750.00),
    (4, 96, '2026-09-28', '2027-09-28', 13500.00),
    (2, 97, '2026-08-26', '2026-11-26', 4000.00),
    (2, 97, '2026-12-03', '2027-03-03', 4000.00),
    (2, 98, '2026-11-02', '2027-02-02', 4000.00),
    (2, 99, '2026-11-19', '2027-02-19', 4000.00),
    (1, 100, '2026-06-13', '2026-07-13', 1500.00);
GO
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (3, 100, '2026-07-14', '2027-01-14', 7500.00),
    (2, 101, '2026-11-12', '2027-02-12', 4000.00),
    (5, 102, '2026-10-11', '2026-12-11', 2300.00),
    (1, 102, '2026-12-17', '2027-01-17', 1300.00),
    (2, 103, '2026-08-28', '2026-11-28', 4000.00),
    (2, 103, '2026-12-10', '2027-03-10', 3750.00),
    (2, 104, '2026-11-08', '2027-02-08', 4000.00),
    (3, 105, '2026-08-20', '2027-02-20', 7500.00),
    (1, 106, '2026-01-11', '2026-02-11', 1500.00),
    (4, 106, '2026-02-21', '2027-02-21', 13500.00),
    (3, 107, '2026-08-31', '2027-02-28', 7500.00),
    (2, 108, '2026-10-22', '2027-01-22', 3500.00),
    (2, 109, '2026-11-08', '2027-02-08', 3900.00),
    (2, 110, '2026-10-06', '2027-01-06', 4000.00),
    (1, 111, '2026-10-05', '2026-11-05', 1500.00),
    (3, 111, '2026-11-23', '2027-05-23', 7500.00),
    (5, 112, '2026-07-12', '2026-09-12', 2300.00),
    (3, 112, '2026-09-26', '2027-03-26', 7500.00),
    (1, 113, '2026-12-07', '2027-01-07', 1500.00),
    (1, 114, '2026-11-10', '2026-12-10', 1500.00),
    (1, 114, '2026-12-16', '2027-01-16', 1500.00),
    (3, 115, '2026-09-23', '2027-03-23', 7500.00),
    (2, 116, '2026-10-15', '2027-01-15', 4000.00),
    (2, 117, '2026-11-20', '2027-02-20', 4000.00),
    (2, 118, '2026-12-02', '2027-03-02', 3700.00),
    (2, 119, '2026-12-16', '2027-03-16', 4000.00),
    (1, 120, '2026-11-08', '2026-12-08', 1500.00),
    (1, 120, '2026-12-17', '2027-01-17', 1500.00),
    (2, 121, '2026-12-17', '2027-03-17', 3750.00),
    (1, 122, '2026-10-03', '2026-11-03', 1500.00),
    (2, 122, '2026-11-18', '2027-02-18', 3800.00),
    (1, 123, '2026-12-17', '2027-01-17', 1200.00),
    (1, 124, '2026-08-27', '2026-09-27', 1500.00),
    (2, 124, '2026-10-03', '2027-01-03', 4000.00),
    (5, 125, '2026-09-27', '2026-11-27', 2600.00),
    (3, 125, '2026-12-05', '2027-06-05', 7400.00),
    (1, 126, '2026-12-09', '2027-01-09', 1200.00),
    (4, 127, '2026-10-10', '2027-10-10', 13500.00),
    (4, 128, '2026-04-25', '2027-04-25', 13500.00),
    (2, 129, '2026-11-12', '2027-02-12', 3800.00),
    (4, 130, '2026-09-09', '2027-09-09', 13250.00),
    (2, 131, '2026-10-06', '2027-01-06', 3900.00),
    (3, 132, '2026-09-19', '2027-03-19', 7250.00),
    (5, 133, '2026-06-06', '2026-08-06', 2600.00),
    (3, 133, '2026-08-19', '2027-02-19', 7500.00),
    (1, 134, '2026-12-14', '2027-01-14', 1350.00),
    (2, 135, '2026-11-18', '2027-02-18', 3700.00),
    (1, 136, '2026-10-25', '2026-11-25', 1500.00),
    (1, 136, '2026-12-12', '2027-01-12', 1500.00),
    (3, 137, '2026-09-16', '2027-03-16', 7400.00),
    (1, 138, '2026-06-17', '2026-07-17', 1500.00),
    (3, 138, '2026-07-21', '2027-01-21', 7500.00),
    (3, 139, '2026-09-03', '2027-03-03', 7500.00),
    (2, 140, '2026-08-26', '2026-11-26', 4000.00),
    (1, 140, '2026-12-10', '2027-01-10', 1500.00),
    (3, 141, '2026-07-24', '2027-01-24', 7500.00),
    (1, 142, '2026-12-14', '2027-01-14', 1500.00),
    (2, 143, '2026-09-05', '2026-12-05', 4000.00),
    (1, 143, '2026-12-20', '2027-01-20', 1500.00),
    (1, 144, '2026-07-10', '2026-08-10', 1500.00);
GO
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (3, 144, '2026-08-30', '2027-02-28', 7000.00),
    (1, 145, '2026-06-30', '2026-07-31', 1500.00),
    (3, 145, '2026-08-02', '2027-02-02', 7500.00),
    (2, 146, '2026-05-25', '2026-08-25', 4000.00),
    (3, 146, '2026-09-13', '2027-03-13', 7200.00),
    (2, 147, '2026-08-18', '2026-11-18', 4000.00),
    (4, 147, '2026-12-04', '2027-12-04', 13500.00),
    (4, 148, '2026-01-15', '2027-01-15', 13000.00),
    (3, 149, '2026-09-29', '2027-03-29', 7500.00),
    (2, 150, '2026-04-26', '2026-07-26', 3700.00),
    (3, 150, '2026-08-07', '2027-02-07', 7500.00),
    (2, 151, '2026-10-29', '2027-01-29', 4000.00),
    (2, 152, '2026-10-30', '2027-01-30', 4000.00),
    (3, 153, '2026-08-30', '2027-02-28', 7500.00),
    (2, 154, '2026-03-10', '2026-06-10', 4000.00),
    (4, 154, '2026-06-15', '2027-06-15', 13300.00),
    (2, 155, '2026-11-10', '2027-02-10', 4000.00),
    (3, 156, '2026-08-11', '2027-02-11', 7500.00),
    (1, 157, '2026-12-17', '2027-01-17', 1250.00),
    (3, 158, '2026-07-07', '2027-01-07', 7500.00),
    (3, 159, '2026-08-16', '2027-02-16', 7500.00),
    (2, 160, '2026-09-05', '2026-12-05', 3750.00),
    (1, 160, '2026-12-14', '2027-01-14', 1500.00),
    (1, 161, '2026-10-18', '2026-11-18', 1500.00),
    (2, 161, '2026-11-26', '2027-02-26', 4000.00),
    (3, 162, '2026-07-19', '2027-01-19', 7500.00),
    (1, 163, '2026-12-02', '2027-01-02', 1200.00),
    (2, 164, '2026-12-19', '2027-03-19', 4000.00),
    (2, 165, '2026-11-11', '2027-02-11', 4000.00),
    (2, 166, '2026-10-20', '2027-01-20', 3900.00),
    (1, 167, '2026-12-16', '2027-01-16', 1500.00),
    (1, 168, '2026-06-21', '2026-07-21', 1500.00),
    (3, 168, '2026-07-31', '2027-01-31', 7500.00),
    (2, 169, '2026-10-26', '2027-01-26', 4000.00),
    (1, 170, '2026-11-05', '2026-12-05', 1500.00),
    (1, 170, '2026-12-08', '2027-01-08', 1500.00),
    (5, 171, '2026-09-12', '2026-11-12', 2600.00),
    (4, 171, '2026-11-13', '2027-11-13', 13200.00),
    (2, 172, '2026-12-06', '2027-03-06', 4000.00),
    (2, 173, '2026-08-27', '2026-11-27', 3500.00),
    (3, 173, '2026-12-03', '2027-06-03', 7500.00),
    (2, 174, '2026-10-23', '2027-01-23', 4000.00),
    (5, 175, '2026-09-24', '2026-11-24', 2600.00),
    (2, 175, '2026-12-09', '2027-03-09', 4000.00),
    (1, 176, '2026-06-01', '2026-07-01', 1500.00),
    (3, 176, '2026-07-09', '2027-01-09', 7500.00),
    (4, 177, '2026-06-20', '2027-06-20', 13500.00),
    (1, 178, '2026-04-05', '2026-05-05', 1200.00),
    (4, 178, '2026-05-08', '2027-05-08', 13500.00),
    (5, 179, '2026-10-04', '2026-12-04', 2600.00),
    (1, 179, '2026-12-13', '2027-01-13', 1500.00),
    (2, 180, '2026-10-25', '2027-01-25', 4000.00),
    (2, 181, '2026-12-10', '2027-03-10', 3500.00),
    (2, 182, '2026-09-13', '2026-12-13', 4000.00),
    (1, 182, '2026-12-19', '2027-01-19', 1500.00),
    (1, 183, '2026-10-05', '2026-11-05', 1500.00),
    (2, 183, '2026-11-24', '2027-02-24', 4000.00),
    (2, 184, '2026-12-12', '2027-03-12', 4000.00),
    (1, 185, '2026-12-16', '2027-01-16', 1500.00),
    (1, 186, '2026-11-09', '2026-12-09', 1500.00);
GO
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (2, 186, '2026-12-20', '2027-03-20', 4000.00),
    (3, 187, '2026-07-20', '2027-01-20', 7500.00),
    (1, 188, '2026-09-17', '2026-10-17', 1500.00),
    (3, 188, '2026-11-05', '2027-05-05', 7500.00),
    (3, 189, '2026-09-16', '2027-03-16', 7300.00),
    (3, 190, '2026-09-08', '2027-03-08', 7200.00),
    (3, 191, '2026-12-18', '2027-06-18', 7500.00),
    (2, 192, '2026-11-18', '2027-02-18', 4000.00),
    (2, 193, '2026-07-31', '2026-10-31', 4000.00),
    (2, 193, '2026-11-11', '2027-02-11', 4000.00),
    (2, 194, '2026-11-18', '2027-02-18', 4000.00),
    (1, 195, '2026-09-17', '2026-10-17', 1500.00),
    (2, 195, '2026-10-29', '2027-01-29', 3900.00),
    (3, 196, '2026-10-21', '2027-04-21', 7500.00),
    (2, 197, '2026-09-06', '2026-12-06', 4000.00),
    (1, 197, '2026-12-16', '2027-01-16', 1500.00),
    (1, 198, '2026-09-01', '2026-10-01', 1200.00),
    (3, 199, '2026-02-28', '2026-08-28', 7500.00),
    (1, 200, '2026-11-06', '2026-12-06', 1500.00),
    (5, 201, '2026-07-28', '2026-09-28', 2600.00),
    (3, 202, '2026-03-10', '2026-09-10', 7200.00),
    (1, 203, '2026-08-25', '2026-09-25', 1500.00),
    (1, 204, '2026-08-28', '2026-09-28', 1500.00),
    (2, 205, '2026-07-28', '2026-10-28', 4000.00),
    (1, 206, '2026-11-19', '2026-12-19', 1500.00),
    (1, 207, '2026-07-29', '2026-08-29', 1500.00),
    (1, 208, '2026-07-29', '2026-08-29', 1500.00),
    (1, 209, '2026-09-01', '2026-10-01', 1350.00),
    (2, 210, '2026-09-19', '2026-12-19', 4000.00),
    (1, 211, '2026-10-15', '2026-11-15', 1500.00),
    (1, 212, '2026-10-11', '2026-11-11', 1500.00),
    (1, 213, '2026-09-29', '2026-10-29', 1500.00),
    (1, 214, '2026-11-15', '2026-12-15', 1200.00),
    (5, 215, '2026-07-01', '2026-09-01', 2600.00),
    (1, 216, '2026-11-08', '2026-12-08', 1500.00),
    (1, 217, '2026-09-04', '2026-10-04', 1500.00),
    (2, 218, '2026-09-15', '2026-12-15', 4000.00),
    (5, 219, '2026-06-21', '2026-08-21', 2600.00),
    (1, 220, '2026-10-28', '2026-11-28', 1500.00),
    (1, 221, '2026-08-16', '2026-09-16', 1500.00),
    (5, 222, '2026-06-23', '2026-08-23', 2600.00),
    (1, 223, '2026-08-01', '2026-09-01', 1500.00),
    (5, 224, '2026-06-13', '2026-08-13', 2600.00),
    (2, 225, '2026-09-13', '2026-12-13', 4000.00),
    (1, 226, '2026-09-17', '2026-10-17', 1500.00),
    (1, 227, '2026-08-08', '2026-09-08', 1200.00),
    (3, 228, '2026-03-18', '2026-09-18', 7500.00),
    (1, 229, '2026-09-22', '2026-10-22', 1500.00),
    (3, 230, '2026-03-11', '2026-09-11', 7500.00),
    (1, 231, '2026-10-27', '2026-11-27', 1500.00),
    (5, 232, '2026-07-27', '2026-09-27', 2600.00),
    (1, 233, '2026-10-13', '2026-11-13', 1500.00),
    (2, 234, '2026-06-15', '2026-09-15', 3800.00),
    (1, 235, '2026-08-15', '2026-09-15', 1500.00),
    (5, 236, '2026-07-14', '2026-09-14', 2600.00),
    (2, 237, '2026-06-02', '2026-09-02', 3750.00),
    (1, 238, '2026-09-10', '2026-10-10', 1500.00),
    (3, 239, '2026-03-10', '2026-09-10', 7500.00),
    (1, 240, '2026-10-21', '2026-11-21', 1500.00),
    (5, 241, '2026-07-20', '2026-09-20', 2450.00);
GO
INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
VALUES
    (1, 242, '2026-08-08', '2026-09-08', 1200.00),
    (1, 243, '2026-11-13', '2026-12-13', 1300.00),
    (3, 244, '2026-03-04', '2026-09-04', 7500.00),
    (2, 245, '2026-05-29', '2026-08-29', 4000.00),
    (1, 246, '2026-08-13', '2026-09-13', 1500.00),
    (1, 247, '2026-11-10', '2026-12-10', 1500.00),
    (1, 248, '2026-09-10', '2026-10-10', 1250.00),
    (5, 249, '2026-07-13', '2026-09-13', 2500.00),
    (1, 250, '2026-10-06', '2026-11-06', 1500.00),
    (2, 251, '2026-09-04', '2026-12-04', 4000.00),
    (2, 252, '2026-08-09', '2026-11-09', 4000.00),
    (1, 253, '2026-11-12', '2026-12-12', 1500.00),
    (2, 253, '2027-01-02', '2027-04-02', 4000.00),
    (1, 254, '2026-11-01', '2026-12-01', 1500.00),
    (3, 254, '2027-01-05', '2027-07-05', 7500.00),
    (1, 255, '2027-01-12', '2027-02-12', 1500.00),
    (1, 256, '2026-11-15', '2026-12-15', 1500.00),
    (1, 256, '2027-01-02', '2027-02-02', 1500.00),
    (3, 257, '2027-01-03', '2027-07-03', 7500.00),
    (1, 258, '2026-10-23', '2026-11-23', 1500.00),
    (2, 258, '2027-01-13', '2027-04-13', 4000.00),
    (1, 259, '2027-01-12', '2027-02-12', 1500.00),
    (2, 260, '2027-01-03', '2027-04-03', 4000.00),
    (2, 261, '2027-01-04', '2027-04-04', 4000.00),
    (1, 262, '2026-11-16', '2026-12-16', 1500.00),
    (1, 262, '2027-01-12', '2027-02-12', 1200.00),
    (1, 263, '2026-11-07', '2026-12-07', 1500.00),
    (1, 263, '2027-01-15', '2027-02-15', 1500.00),
    (1, 264, '2027-01-05', '2027-02-05', 1200.00);
GO

-- 6.8 Extended PT Session Bookings (102 Non-Overlapping Appointments)
INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
VALUES
    (47, 3, '2026-11-23', '09:00:00', 60, N'Completed'),
    (33, 1, '2026-11-24', '13:00:00', 90, N'Completed'),
    (97, 4, '2026-11-24', '14:00:00', 30, N'Completed'),
    (150, 4, '2026-11-25', '16:00:00', 60, N'Completed'),
    (89, 1, '2026-11-26', '10:00:00', 90, N'Completed'),
    (69, 3, '2026-11-26', '14:00:00', 90, N'Completed'),
    (46, 2, '2026-11-26', '18:00:00', 45, N'Completed'),
    (94, 1, '2026-11-27', '09:00:00', 60, N'Completed'),
    (30, 4, '2026-11-27', '09:00:00', 60, N'Completed'),
    (218, 4, '2026-11-27', '13:00:00', 45, N'Completed'),
    (107, 4, '2026-11-27', '19:00:00', 60, N'Completed'),
    (133, 1, '2026-11-28', '09:00:00', 90, N'Cancelled'),
    (143, 2, '2026-11-28', '11:00:00', 45, N'Completed'),
    (132, 2, '2026-11-28', '13:00:00', 60, N'Completed'),
    (170, 4, '2026-11-29', '09:00:00', 60, N'Completed'),
    (174, 2, '2026-11-29', '12:00:00', 30, N'Completed'),
    (38, 2, '2026-11-29', '16:00:00', 60, N'Cancelled'),
    (76, 3, '2026-11-29', '18:00:00', 60, N'Completed'),
    (18, 3, '2026-12-01', '13:00:00', 30, N'Completed'),
    (243, 2, '2026-12-03', '13:00:00', 90, N'Completed'),
    (132, 3, '2026-12-03', '16:00:00', 60, N'Completed'),
    (162, 4, '2026-12-04', '11:00:00', 60, N'Completed'),
    (116, 2, '2026-12-04', '14:00:00', 60, N'Completed'),
    (146, 3, '2026-12-04', '18:00:00', 60, N'Completed'),
    (180, 3, '2026-12-05', '11:00:00', 60, N'Completed'),
    (132, 1, '2026-12-05', '12:00:00', 60, N'Completed'),
    (247, 1, '2026-12-05', '16:00:00', 60, N'Completed'),
    (89, 2, '2026-12-05', '17:00:00', 30, N'Completed'),
    (68, 4, '2026-12-06', '17:00:00', 90, N'Completed'),
    (17, 1, '2026-12-07', '13:00:00', 60, N'Cancelled'),
    (151, 1, '2026-12-07', '18:00:00', 60, N'Completed'),
    (206, 1, '2026-12-08', '09:00:00', 45, N'Completed'),
    (95, 3, '2026-12-08', '10:00:00', 60, N'Completed'),
    (82, 2, '2026-12-08', '12:00:00', 60, N'Completed'),
    (32, 2, '2026-12-08', '15:00:00', 60, N'Completed'),
    (16, 3, '2026-12-08', '16:00:00', 60, N'Completed'),
    (153, 4, '2026-12-09', '15:00:00', 45, N'Completed'),
    (43, 3, '2026-12-09', '18:00:00', 30, N'Cancelled'),
    (172, 3, '2026-12-10', '10:00:00', 45, N'Completed'),
    (76, 1, '2026-12-10', '14:00:00', 45, N'Completed'),
    (45, 2, '2026-12-10', '15:00:00', 90, N'Completed'),
    (74, 1, '2026-12-10', '18:00:00', 60, N'Completed'),
    (112, 4, '2026-12-11', '09:00:00', 60, N'Completed'),
    (55, 1, '2026-12-11', '12:00:00', 45, N'Completed'),
    (178, 1, '2026-12-11', '13:00:00', 60, N'Completed'),
    (89, 2, '2026-12-11', '19:00:00', 60, N'Completed'),
    (42, 3, '2026-12-12', '14:00:00', 60, N'Completed'),
    (28, 1, '2026-12-12', '16:00:00', 30, N'Completed'),
    (65, 3, '2026-12-13', '09:00:00', 60, N'Cancelled'),
    (174, 4, '2026-12-13', '14:00:00', 60, N'Completed');
GO
INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
VALUES
    (170, 3, '2026-12-15', '16:00:00', 60, N'Completed'),
    (118, 3, '2026-12-15', '17:00:00', 30, N'Completed'),
    (62, 2, '2026-12-16', '09:00:00', 60, N'Completed'),
    (55, 3, '2026-12-16', '10:00:00', 60, N'Completed'),
    (193, 4, '2026-12-16', '12:00:00', 60, N'Completed'),
    (47, 1, '2026-12-16', '13:00:00', 45, N'Completed'),
    (152, 1, '2026-12-16', '16:00:00', 60, N'Completed'),
    (60, 1, '2026-12-16', '18:00:00', 60, N'Completed'),
    (167, 4, '2026-12-16', '19:00:00', 30, N'Completed'),
    (128, 4, '2026-12-17', '10:00:00', 30, N'Completed'),
    (134, 4, '2026-12-17', '13:00:00', 60, N'Cancelled'),
    (178, 3, '2026-12-17', '14:00:00', 60, N'Completed'),
    (190, 1, '2026-12-17', '15:00:00', 90, N'Completed'),
    (18, 1, '2026-12-18', '12:00:00', 60, N'Completed'),
    (34, 3, '2026-12-19', '09:00:00', 60, N'Completed'),
    (132, 4, '2026-12-19', '13:00:00', 60, N'Completed'),
    (156, 2, '2026-12-20', '13:00:00', 30, N'Completed'),
    (35, 4, '2026-12-20', '14:00:00', 45, N'Completed'),
    (32, 2, '2026-12-20', '18:00:00', 30, N'Completed'),
    (75, 3, '2026-12-21', '14:00:00', 60, N'Scheduled'),
    (194, 4, '2026-12-21', '16:00:00', 30, N'Scheduled'),
    (118, 2, '2026-12-21', '17:00:00', 60, N'Scheduled'),
    (168, 4, '2026-12-21', '17:00:00', 90, N'Scheduled'),
    (104, 1, '2026-12-22', '10:00:00', 30, N'Scheduled'),
    (126, 4, '2026-12-22', '11:00:00', 60, N'Scheduled'),
    (159, 3, '2026-12-22', '13:00:00', 60, N'Scheduled'),
    (169, 2, '2026-12-22', '15:00:00', 60, N'Scheduled'),
    (166, 1, '2026-12-22', '17:00:00', 60, N'Scheduled'),
    (196, 4, '2026-12-23', '10:00:00', 30, N'Scheduled'),
    (125, 2, '2026-12-23', '15:00:00', 60, N'Scheduled'),
    (52, 2, '2026-12-23', '16:00:00', 90, N'Cancelled'),
    (81, 3, '2026-12-23', '16:00:00', 60, N'Scheduled'),
    (190, 4, '2026-12-23', '17:00:00', 60, N'Scheduled'),
    (139, 3, '2026-12-24', '12:00:00', 60, N'Scheduled'),
    (122, 2, '2026-12-24', '18:00:00', 45, N'Scheduled'),
    (82, 3, '2026-12-24', '19:00:00', 45, N'Scheduled'),
    (147, 2, '2026-12-25', '12:00:00', 45, N'Scheduled'),
    (92, 3, '2026-12-25', '13:00:00', 45, N'Scheduled'),
    (135, 2, '2026-12-25', '15:00:00', 30, N'Scheduled'),
    (194, 3, '2026-12-25', '18:00:00', 60, N'Scheduled'),
    (49, 2, '2026-12-26', '09:00:00', 60, N'Scheduled'),
    (17, 1, '2026-12-26', '17:00:00', 90, N'Scheduled'),
    (196, 1, '2026-12-27', '09:00:00', 60, N'Scheduled'),
    (80, 4, '2026-12-27', '09:00:00', 60, N'Scheduled'),
    (92, 2, '2026-12-27', '11:00:00', 45, N'Scheduled'),
    (176, 2, '2026-12-27', '13:00:00', 30, N'Scheduled'),
    (162, 3, '2026-12-27', '16:00:00', 60, N'Scheduled'),
    (127, 1, '2026-12-27', '18:00:00', 60, N'Scheduled'),
    (47, 4, '2026-12-28', '09:00:00', 60, N'Scheduled'),
    (66, 2, '2026-12-28', '10:00:00', 60, N'Scheduled');
GO
INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
VALUES
    (173, 1, '2026-12-28', '12:00:00', 30, N'Scheduled'),
    (38, 3, '2026-12-28', '19:00:00', 60, N'Scheduled');
GO

/* ============================================================================
   SECTION 7: OPERATIONAL VIEW OUTPUT QUERIES (READY FOR LIVE SSMS DEMO)
   ============================================================================ */

-- 7.1 Current Subscription Status & Renewal Action List (Latest Contract per Member)
SELECT
    MemberID, MemberFullName, PlanName, StartDate, EndDate,
    SubscriptionStatus, DaysRemaining, RenewalAlert
FROM dbo.vw_ActiveMemberSubscriptions
WHERE IsLatestContract = 1
ORDER BY MemberID;

-- 7.2 Weekly Trainer Workload & Payroll Summary
SELECT
    WeekStartDate, WeekEndDate, TrainerFullName, Specialty,
    TotalBookings, CompletedSessions, ScheduledSessions, CancelledSessions,
    ActiveWorkloadHours, CompletedPayoutTRY
FROM dbo.vw_TrainerWeeklyWorkload
ORDER BY WeekStartDate DESC, TrainerID;

-- 7.3 Monthly Subscription Revenue Report by Plan
SELECT
    YearMonth, PlanName, CurrentCatalogFee, SubscriptionsSold,
    TotalRevenueTRY, AvgPaidAmountTRY, CatalogVarianceTRY
FROM dbo.vw_MonthlyPlanRevenue
ORDER BY RevenueYear, RevenueMonth, PlanID;

-- 7.4 Upcoming Reception Schedule (Monday, 2026-12-14)
SELECT
    BookingID, BookingDate, StartTime, EndTime, DurationMinutes,
    TrainerFullName, Specialty, MemberFullName, BookingStatus, SubscriptionStatusOnDate
FROM dbo.vw_DailySessionSchedule
WHERE BookingDate >= '2026-12-14' AND BookingStatus <> N'Cancelled'
ORDER BY BookingDate, StartTime, TrainerID;
GO

/* ============================================================================
   SECTION 8: AUTOMATED INTEGRITY & BUSINESS RULE VERIFICATION TEST SUITE
   (Each negative test is wrapped in TRY...CATCH; positive tests roll back cleanly)
   ============================================================================ */
PRINT N'======================================================================';
PRINT N'CROSSZONE DBMS — AUTOMATED VERIFICATION SUITE';
PRINT N'======================================================================';

-- TEST 1: Exact-slot trainer double-booking MUST fail via UX_Trainer_ActiveSlot (Error 2601)
BEGIN TRY
    INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
    VALUES (7, 1, '2026-12-14', '10:00:00', 60, N'Scheduled');
    PRINT N'[FAIL] Test 1: Exact-slot double-booking was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 1 (Exact-Slot Block): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

-- TEST 2: Partial interval overlap (10:30 during 10:00-11:00) MUST fail via trg_PreventBookingOverlap (Error 50001)
BEGIN TRY
    INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
    VALUES (7, 1, '2026-12-14', '10:30:00', 60, N'Scheduled');
    PRINT N'[FAIL] Test 2: Partial trainer overlap was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 2 (Partial Trainer Overlap Block): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

-- TEST 3: Member double-booking with a different trainer at same time MUST fail (Error 50002)
BEGIN TRY
    INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
    VALUES (1, 2, '2026-12-14', '10:30:00', 45, N'Scheduled');
    PRINT N'[FAIL] Test 3: Member simultaneous double-booking was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 3 (Member Overlap Block): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

-- TEST 4: Back-to-back booking (12:00 right after 11:00-12:00) MUST succeed (rolled back after check)
BEGIN TRY
    BEGIN TRANSACTION;
        DECLARE @TestBid INT;
        EXEC dbo.sp_BookTrainingSession
            @MemberID = 7, @TrainerID = 1, @BookingDate = '2026-12-14',
            @StartTime = '12:00:00', @DurationMinutes = 60, @NewBookingID = @TestBid OUTPUT;
        PRINT N'[PASS] Test 4 (Back-to-Back Booking Allowed): Created BookingID = ' + CAST(@TestBid AS NVARCHAR(10));
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'[FAIL] Test 4: ' + ERROR_MESSAGE();
END CATCH;

-- TEST 5: Referential Integrity (ON DELETE NO ACTION) blocks deleting referenced Trainer 5 (Error 547)
BEGIN TRY
    DELETE FROM dbo.tbl_TRAINERS WHERE TrainerID = 5;
    PRINT N'[FAIL] Test 5: Referenced trainer deletion was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 5 (Referential Integrity NO ACTION): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

-- TEST 6: CHECK Constraints block EndDate <= StartDate & invalid DurationMinutes (Error 547)
BEGIN TRY
    INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
    VALUES (1, 1, '2026-12-20', '2026-12-20', 1500.00);
    PRINT N'[FAIL] Test 6a: EndDate <= StartDate was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 6a (Date Range CHECK): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

BEGIN TRY
    INSERT INTO dbo.tbl_SESSION_BOOKINGS (MemberID, TrainerID, BookingDate, StartTime, DurationMinutes, BookingStatus)
    VALUES (7, 4, '2026-12-18', '15:00:00', 50, N'Scheduled');
    PRINT N'[FAIL] Test 6b: Invalid DurationMinutes=50 was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 6b (Duration CHECK): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

-- TEST 7: Filtered Unique Email Index blocks duplicate non-NULL email (Error 2601)
BEGIN TRY
    INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email)
    VALUES (N'Test', N'User', N'+905399999999', N'ayse.demir@mail.com');
    PRINT N'[FAIL] Test 7: Duplicate non-NULL email was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 7 (Filtered Unique Email): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

-- TEST 8: Stored Procedure rejects Expired Member (50013) & Inactive Trainer (50012)
BEGIN TRY
    EXEC dbo.sp_BookTrainingSession
        @MemberID = 2, @TrainerID = 1, @BookingDate = '2026-12-18', @StartTime = '14:00:00', @DurationMinutes = 60;
    PRINT N'[FAIL] Test 8a: Expired member booking was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 8a (SP Expired Member Block): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

BEGIN TRY
    EXEC dbo.sp_BookTrainingSession
        @MemberID = 1, @TrainerID = 5, @BookingDate = '2026-12-18', @StartTime = '14:00:00', @DurationMinutes = 60;
    PRINT N'[FAIL] Test 8b: Inactive trainer booking was unexpectedly allowed.';
END TRY
BEGIN CATCH
    PRINT N'[PASS] Test 8b (SP Inactive Trainer Block): Error ' + CAST(ERROR_NUMBER() AS NVARCHAR(10)) + N' — ' + ERROR_MESSAGE();
END CATCH;

PRINT N'======================================================================';
PRINT N'VERIFICATION COMPLETE — DATABASE READY FOR PRODUCTION / DEMO.';
PRINT N'======================================================================';
GO
