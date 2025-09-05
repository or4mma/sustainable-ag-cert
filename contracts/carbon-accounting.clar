
;; title: Sustainable Agriculture Carbon Accounting Contract
;; version: 1.0.0
;; summary: Manages carbon emission tracking, sequestration monitoring, and carbon credit generation
;; description: Carbon accounting contract for tracking farm-level carbon footprint and generating environmental impact reports

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-FARM-NOT-FOUND (err u301))
(define-constant ERR-INVALID-CARBON-DATA (err u302))
(define-constant ERR-RECORD-NOT-FOUND (err u303))
(define-constant ERR-INVALID-ACTIVITY-TYPE (err u304))
(define-constant ERR-CREDIT-NOT-FOUND (err u305))
(define-constant ERR-INSUFFICIENT-CREDITS (err u306))
(define-constant ERR-INVALID-PERIOD (err u307))

;; Carbon activity type constants
(define-constant ACTIVITY-FERTILIZER-USE u1)
(define-constant ACTIVITY-MACHINERY-OPERATION u2)
(define-constant ACTIVITY-LIVESTOCK u3)
(define-constant ACTIVITY-ENERGY-CONSUMPTION u4)
(define-constant ACTIVITY-SOIL-SEQUESTRATION u5)
(define-constant ACTIVITY-TREE-PLANTING u6)
(define-constant ACTIVITY-COVER-CROPS u7)
(define-constant ACTIVITY-COMPOSTING u8)

;; Measurement units (kg CO2 equivalent)
(define-constant CARBON-UNIT-MULTIPLIER u1000) ;; For precision in calculations

;; Contract administrator
(define-data-var contract-admin principal tx-sender)

;; Counter variables
(define-data-var next-record-id uint u1)
(define-data-var next-credit-id uint u1)
(define-data-var next-report-id uint u1)
(define-data-var total-carbon-sequestered uint u0)
(define-data-var total-carbon-emitted uint u0)

;; Farm carbon profiles
(define-map farm-carbon-profiles
  { farm-id: principal }
  {
    tracking-start-block: uint,
    total-emissions: uint, ;; kg CO2 equivalent * 1000
    total-sequestration: uint, ;; kg CO2 equivalent * 1000
    net-carbon-impact: int, ;; positive = net sequestration, negative = net emission
    available-credits: uint,
    last-calculation-block: uint,
    verification-status: bool,
    active: bool
  }
)

;; Carbon activity records
(define-map carbon-records
  { record-id: uint }
  {
    farm-id: principal,
    activity-type: uint,
    carbon-amount: uint, ;; kg CO2 equivalent * 1000
    is-emission: bool, ;; true for emissions, false for sequestration
    measurement-block: uint,
    measurement-period: uint, ;; period in blocks the measurement covers
    verification-hash: (string-ascii 64),
    methodology: (string-ascii 100),
    verified: bool,
    verifier-id: (optional principal)
  }
)

;; Carbon credits
(define-map carbon-credits
  { credit-id: uint }
  {
    farm-id: principal,
    credit-amount: uint, ;; kg CO2 equivalent * 1000
    generation-block: uint,
    expiry-block: uint,
    status: (string-ascii 20), ;; "active", "retired", "transferred"
    metadata-hash: (string-ascii 64),
    current-owner: principal
  }
)

;; Carbon impact reports
(define-map impact-reports
  { report-id: uint }
  {
    farm-id: principal,
    reporting-period-start: uint,
    reporting-period-end: uint,
    total-emissions: uint,
    total-sequestration: uint,
    net-impact: int,
    report-block: uint,
    report-hash: (string-ascii 64),
    verified: bool
  }
)

;; Authorized carbon verifiers
(define-map carbon-verifiers
  { verifier-id: principal }
  {
    name: (string-ascii 100),
    certification-level: uint, ;; 1=basic, 2=intermediate, 3=advanced
    records-verified: uint,
    reputation-score: uint,
    active: bool,
    authorization-block: uint
  }
)

;; Initialize carbon tracking for a farm
(define-public (initialize-carbon-tracking (farm-id principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (map-set farm-carbon-profiles
      { farm-id: farm-id }
      {
        tracking-start-block: block-height,
        total-emissions: u0,
        total-sequestration: u0,
        net-carbon-impact: 0,
        available-credits: u0,
        last-calculation-block: block-height,
        verification-status: false,
        active: true
      }
    )
    (ok farm-id)
  )
)

;; Authorize a carbon verifier
(define-public (authorize-verifier (verifier-id principal) (name (string-ascii 100)) (certification-level uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= certification-level u1) (<= certification-level u3)) ERR-INVALID-CARBON-DATA)
    (map-set carbon-verifiers
      { verifier-id: verifier-id }
      {
        name: name,
        certification-level: certification-level,
        records-verified: u0,
        reputation-score: u85, ;; Starting reputation
        active: true,
        authorization-block: block-height
      }
    )
    (ok verifier-id)
  )
)

;; Record carbon activity (emissions or sequestration)
(define-public (record-carbon-activity
  (farm-id principal)
  (activity-type uint)
  (carbon-amount uint)
  (is-emission bool)
  (measurement-period uint)
  (verification-hash (string-ascii 64))
  (methodology (string-ascii 100))
)
  (let (
    (record-id (var-get next-record-id))
    (farm-profile (unwrap! (map-get? farm-carbon-profiles { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
  )
    ;; Verify activity type is valid
    (asserts! (and (>= activity-type u1) (<= activity-type u8)) ERR-INVALID-ACTIVITY-TYPE)
    ;; Verify carbon amount is reasonable (non-zero)
    (asserts! (> carbon-amount u0) ERR-INVALID-CARBON-DATA)
    
    (map-set carbon-records
      { record-id: record-id }
      {
        farm-id: farm-id,
        activity-type: activity-type,
        carbon-amount: carbon-amount,
        is-emission: is-emission,
        measurement-block: block-height,
        measurement-period: measurement-period,
        verification-hash: verification-hash,
        methodology: methodology,
        verified: false,
        verifier-id: none
      }
    )
    
    ;; Update global counters
    (if is-emission
      (var-set total-carbon-emitted (+ (var-get total-carbon-emitted) carbon-amount))
      (var-set total-carbon-sequestered (+ (var-get total-carbon-sequestered) carbon-amount))
    )
    
    (var-set next-record-id (+ record-id u1))
    (ok record-id)
  )
)

;; Verify carbon record (only authorized verifiers)
(define-public (verify-carbon-record (record-id uint))
  (let (
    (verifier-id tx-sender)
    (record (unwrap! (map-get? carbon-records { record-id: record-id }) ERR-RECORD-NOT-FOUND))
    (verifier (unwrap! (map-get? carbon-verifiers { verifier-id: verifier-id }) ERR-NOT-AUTHORIZED))
    (farm-profile (unwrap! (map-get? farm-carbon-profiles { farm-id: (get farm-id record) }) ERR-FARM-NOT-FOUND))
  )
    (asserts! (get active verifier) ERR-NOT-AUTHORIZED)
    
    ;; Mark record as verified
    (map-set carbon-records
      { record-id: record-id }
      (merge record {
        verified: true,
        verifier-id: (some verifier-id)
      })
    )
    
    ;; Update farm carbon profile
    (let (
      (new-emissions (if (get is-emission record) 
                       (+ (get total-emissions farm-profile) (get carbon-amount record))
                       (get total-emissions farm-profile)))
      (new-sequestration (if (not (get is-emission record))
                          (+ (get total-sequestration farm-profile) (get carbon-amount record))
                          (get total-sequestration farm-profile)))
      (new-net-impact (- (to-int new-sequestration) (to-int new-emissions)))
    )
      (map-set farm-carbon-profiles
        { farm-id: (get farm-id record) }
        (merge farm-profile {
          total-emissions: new-emissions,
          total-sequestration: new-sequestration,
          net-carbon-impact: new-net-impact,
          last-calculation-block: block-height
        })
      )
      
      ;; Update verifier statistics
      (map-set carbon-verifiers
        { verifier-id: verifier-id }
        (merge verifier {
          records-verified: (+ (get records-verified verifier) u1)
        })
      )
      
      ;; If net sequestration is positive, potentially generate credits
      (if (and (> new-net-impact 0) (not (get is-emission record)))
        (begin
          (try! (generate-carbon-credits (get farm-id record) (get carbon-amount record)))
          (ok true)
        )
        (ok true)
      )
    )
  )
)

;; Generate carbon credits (internal function)
(define-private (generate-carbon-credits (farm-id principal) (credit-amount uint))
  (let (
    (credit-id (var-get next-credit-id))
    (farm-profile (unwrap! (map-get? farm-carbon-profiles { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
    (expiry-block (+ block-height u525600)) ;; ~10 years validity
  )
    (map-set carbon-credits
      { credit-id: credit-id }
      {
        farm-id: farm-id,
        credit-amount: credit-amount,
        generation-block: block-height,
        expiry-block: expiry-block,
        status: "active",
        metadata-hash: "",
        current-owner: farm-id
      }
    )
    
    ;; Update farm profile with available credits
    (map-set farm-carbon-profiles
      { farm-id: farm-id }
      (merge farm-profile {
        available-credits: (+ (get available-credits farm-profile) credit-amount)
      })
    )
    
    (var-set next-credit-id (+ credit-id u1))
    (ok credit-id)
  )
)

;; Transfer carbon credits
(define-public (transfer-carbon-credits (credit-id uint) (recipient principal))
  (let (
    (credit (unwrap! (map-get? carbon-credits { credit-id: credit-id }) ERR-CREDIT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get current-owner credit)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status credit) "active") ERR-INVALID-CARBON-DATA)
    
    (map-set carbon-credits
      { credit-id: credit-id }
      (merge credit {
        current-owner: recipient,
        status: "transferred"
      })
    )
    (ok true)
  )
)

;; Retire carbon credits
(define-public (retire-carbon-credits (credit-id uint))
  (let (
    (credit (unwrap! (map-get? carbon-credits { credit-id: credit-id }) ERR-CREDIT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get current-owner credit)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status credit) "active") ERR-INVALID-CARBON-DATA)
    
    (map-set carbon-credits
      { credit-id: credit-id }
      (merge credit { status: "retired" })
    )
    (ok true)
  )
)

;; Generate carbon impact report
(define-public (generate-impact-report
  (farm-id principal)
  (period-start uint)
  (period-end uint)
  (report-hash (string-ascii 64))
)
  (let (
    (report-id (var-get next-report-id))
    (farm-profile (unwrap! (map-get? farm-carbon-profiles { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
  )
    (asserts! (< period-start period-end) ERR-INVALID-PERIOD)
    
    (map-set impact-reports
      { report-id: report-id }
      {
        farm-id: farm-id,
        reporting-period-start: period-start,
        reporting-period-end: period-end,
        total-emissions: (get total-emissions farm-profile),
        total-sequestration: (get total-sequestration farm-profile),
        net-impact: (get net-carbon-impact farm-profile),
        report-block: block-height,
        report-hash: report-hash,
        verified: false
      }
    )
    
    (var-set next-report-id (+ report-id u1))
    (ok report-id)
  )
)

;; Verify impact report (only verifiers)
(define-public (verify-impact-report (report-id uint))
  (let (
    (verifier-id tx-sender)
    (report (unwrap! (map-get? impact-reports { report-id: report-id }) ERR-RECORD-NOT-FOUND))
    (verifier (unwrap! (map-get? carbon-verifiers { verifier-id: verifier-id }) ERR-NOT-AUTHORIZED))
  )
    (asserts! (get active verifier) ERR-NOT-AUTHORIZED)
    (map-set impact-reports
      { report-id: report-id }
      (merge report { verified: true })
    )
    (ok true)
  )
)

;; Calculate carbon efficiency score (0-100)
(define-private (calculate-efficiency-score (emissions uint) (sequestration uint))
  (if (is-eq emissions u0)
    u100
    (let (
      (efficiency-ratio (/ (* sequestration u100) emissions))
    )
      (if (> efficiency-ratio u100) u100 efficiency-ratio)
    )
  )
)

;; Read-only functions

;; Get farm carbon profile
(define-read-only (get-farm-carbon-profile (farm-id principal))
  (map-get? farm-carbon-profiles { farm-id: farm-id })
)

;; Get carbon record
(define-read-only (get-carbon-record (record-id uint))
  (map-get? carbon-records { record-id: record-id })
)

;; Get carbon credit
(define-read-only (get-carbon-credit (credit-id uint))
  (map-get? carbon-credits { credit-id: credit-id })
)

;; Get impact report
(define-read-only (get-impact-report (report-id uint))
  (map-get? impact-reports { report-id: report-id })
)

;; Get verifier information
(define-read-only (get-verifier (verifier-id principal))
  (map-get? carbon-verifiers { verifier-id: verifier-id })
)

;; Calculate farm carbon efficiency
(define-read-only (get-farm-efficiency (farm-id principal))
  (match (map-get? farm-carbon-profiles { farm-id: farm-id })
    farm-profile
      (calculate-efficiency-score 
        (get total-emissions farm-profile) 
        (get total-sequestration farm-profile)
      )
    u0
  )
)

;; Get global carbon statistics
(define-read-only (get-global-carbon-stats)
  {
    total-carbon-sequestered: (var-get total-carbon-sequestered),
    total-carbon-emitted: (var-get total-carbon-emitted),
    net-global-impact: (- (to-int (var-get total-carbon-sequestered)) (to-int (var-get total-carbon-emitted))),
    next-record-id: (var-get next-record-id),
    next-credit-id: (var-get next-credit-id),
    next-report-id: (var-get next-report-id)
  }
)

