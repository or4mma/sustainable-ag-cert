
;; title: Sustainable Agriculture Monitoring Contract
;; version: 1.0.0
;; summary: Manages field inspections, sensor data, and compliance tracking
;; description: Monitoring contract for logging inspections, IoT sensor data, and tracking compliance status

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-FARM-NOT-FOUND (err u201))
(define-constant ERR-INSPECTION-NOT-FOUND (err u202))
(define-constant ERR-INVALID-COMPLIANCE-SCORE (err u203))
(define-constant ERR-SENSOR-DATA-NOT-FOUND (err u204))
(define-constant ERR-INVALID-SENSOR-TYPE (err u205))
(define-constant ERR-DUPLICATE-INSPECTION (err u206))
(define-constant ERR-INVALID-STATUS (err u207))

;; Compliance status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-COMPLIANT u2)
(define-constant STATUS-NON-COMPLIANT u3)
(define-constant STATUS-UNDER-REVIEW u4)

;; Sensor type constants
(define-constant SENSOR-SOIL-MOISTURE u1)
(define-constant SENSOR-TEMPERATURE u2)
(define-constant SENSOR-PH-LEVEL u3)
(define-constant SENSOR-NUTRIENT-LEVEL u4)
(define-constant SENSOR-CARBON-DIOXIDE u5)
(define-constant SENSOR-WATER-QUALITY u6)

;; Contract administrator
(define-data-var contract-admin principal tx-sender)

;; Counter variables
(define-data-var next-inspection-id uint u1)
(define-data-var next-sensor-reading-id uint u1)
(define-data-var next-event-id uint u1)
(define-data-var total-inspections uint u0)

;; Farm monitoring profiles
(define-map farm-monitoring-profiles
  { farm-id: principal }
  {
    monitoring-start-block: uint,
    compliance-score: uint,
    last-inspection-block: uint,
    total-inspections: uint,
    current-status: uint,
    monitoring-frequency: uint, ;; blocks between required inspections
    active: bool
  }
)

;; Inspection records
(define-map inspections
  { inspection-id: uint }
  {
    farm-id: principal,
    inspector-id: principal,
    inspection-block: uint,
    inspection-type: (string-ascii 50),
    findings: (string-ascii 1000),
    compliance-score: uint, ;; 0-100
    status: uint,
    evidence-hash: (string-ascii 64),
    next-inspection-due: uint
  }
)

;; Sensor data records
(define-map sensor-readings
  { reading-id: uint }
  {
    farm-id: principal,
    sensor-type: uint,
    reading-value: uint,
    reading-block: uint,
    data-hash: (string-ascii 64),
    quality-score: uint, ;; 0-100 data quality indicator
    validated: bool
  }
)

;; Compliance events log
(define-map compliance-events
  { event-id: uint }
  {
    farm-id: principal,
    event-type: (string-ascii 100),
    event-block: uint,
    description: (string-ascii 500),
    severity: uint, ;; 1=low, 2=medium, 3=high, 4=critical
    resolved: bool,
    resolution-block: (optional uint)
  }
)

;; Authorized inspectors
(define-map authorized-inspectors
  { inspector-id: principal }
  {
    name: (string-ascii 100),
    specialization: (list 5 uint),
    inspections-conducted: uint,
    average-quality-score: uint,
    active: bool,
    authorization-block: uint
  }
)

;; Initialize farm monitoring profile
(define-public (initialize-farm-monitoring (farm-id principal) (monitoring-frequency uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (map-set farm-monitoring-profiles
      { farm-id: farm-id }
      {
        monitoring-start-block: block-height,
        compliance-score: u75, ;; Start with baseline score
        last-inspection-block: u0,
        total-inspections: u0,
        current-status: STATUS-PENDING,
        monitoring-frequency: monitoring-frequency,
        active: true
      }
    )
    (ok farm-id)
  )
)

;; Authorize a new inspector
(define-public (authorize-inspector (inspector-id principal) (name (string-ascii 100)) (specialization (list 5 uint)))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (map-set authorized-inspectors
      { inspector-id: inspector-id }
      {
        name: name,
        specialization: specialization,
        inspections-conducted: u0,
        average-quality-score: u80, ;; Initial score
        active: true,
        authorization-block: block-height
      }
    )
    (ok inspector-id)
  )
)

;; Record field inspection
(define-public (record-inspection 
  (farm-id principal) 
  (inspection-type (string-ascii 50)) 
  (findings (string-ascii 1000))
  (compliance-score uint) 
  (evidence-hash (string-ascii 64))
)
  (let (
    (inspection-id (var-get next-inspection-id))
    (inspector-id tx-sender)
    (farm-profile (unwrap! (map-get? farm-monitoring-profiles { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
    (inspector (unwrap! (map-get? authorized-inspectors { inspector-id: inspector-id }) ERR-NOT-AUTHORIZED))
  )
    ;; Verify inspector is authorized
    (asserts! (get active inspector) ERR-NOT-AUTHORIZED)
    ;; Verify compliance score is valid (0-100)
    (asserts! (<= compliance-score u100) ERR-INVALID-COMPLIANCE-SCORE)
    
    ;; Determine status based on compliance score
    (let (
      (new-status (if (>= compliance-score u75) STATUS-COMPLIANT 
                    (if (>= compliance-score u50) STATUS-UNDER-REVIEW STATUS-NON-COMPLIANT)))
      (next-inspection-due (+ block-height (get monitoring-frequency farm-profile)))
    )
      ;; Record inspection
      (map-set inspections
        { inspection-id: inspection-id }
        {
          farm-id: farm-id,
          inspector-id: inspector-id,
          inspection-block: block-height,
          inspection-type: inspection-type,
          findings: findings,
          compliance-score: compliance-score,
          status: new-status,
          evidence-hash: evidence-hash,
          next-inspection-due: next-inspection-due
        }
      )
      
      ;; Update farm monitoring profile
      (map-set farm-monitoring-profiles
        { farm-id: farm-id }
        (merge farm-profile {
          compliance-score: (calculate-weighted-compliance-score (get compliance-score farm-profile) compliance-score (get total-inspections farm-profile)),
          last-inspection-block: block-height,
          total-inspections: (+ (get total-inspections farm-profile) u1),
          current-status: new-status
        })
      )
      
      ;; Update inspector statistics
      (map-set authorized-inspectors
        { inspector-id: inspector-id }
        (merge inspector {
          inspections-conducted: (+ (get inspections-conducted inspector) u1)
        })
      )
      
      (var-set next-inspection-id (+ inspection-id u1))
      (var-set total-inspections (+ (var-get total-inspections) u1))
      (ok inspection-id)
    )
  )
)

;; Log sensor reading
(define-public (log-sensor-reading 
  (farm-id principal) 
  (sensor-type uint) 
  (reading-value uint) 
  (data-hash (string-ascii 64))
  (quality-score uint)
)
  (let (
    (reading-id (var-get next-sensor-reading-id))
    (farm-profile (unwrap! (map-get? farm-monitoring-profiles { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
  )
    ;; Verify sensor type is valid
    (asserts! (and (>= sensor-type u1) (<= sensor-type u6)) ERR-INVALID-SENSOR-TYPE)
    ;; Verify quality score is valid (0-100)
    (asserts! (<= quality-score u100) ERR-INVALID-COMPLIANCE-SCORE)
    
    (map-set sensor-readings
      { reading-id: reading-id }
      {
        farm-id: farm-id,
        sensor-type: sensor-type,
        reading-value: reading-value,
        reading-block: block-height,
        data-hash: data-hash,
        quality-score: quality-score,
        validated: false
      }
    )
    
    (var-set next-sensor-reading-id (+ reading-id u1))
    (ok reading-id)
  )
)

;; Validate sensor reading (only authorized inspectors)
(define-public (validate-sensor-reading (reading-id uint))
  (let (
    (inspector-id tx-sender)
    (reading (unwrap! (map-get? sensor-readings { reading-id: reading-id }) ERR-SENSOR-DATA-NOT-FOUND))
    (inspector (unwrap! (map-get? authorized-inspectors { inspector-id: inspector-id }) ERR-NOT-AUTHORIZED))
  )
    (asserts! (get active inspector) ERR-NOT-AUTHORIZED)
    (map-set sensor-readings
      { reading-id: reading-id }
      (merge reading { validated: true })
    )
    (ok true)
  )
)

;; Log compliance event
(define-public (log-compliance-event 
  (farm-id principal)
  (event-type (string-ascii 100))
  (description (string-ascii 500))
  (severity uint)
)
  (let (
    (event-id (var-get next-event-id))
    (farm-profile (unwrap! (map-get? farm-monitoring-profiles { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
  )
    ;; Verify severity level is valid (1-4)
    (asserts! (and (>= severity u1) (<= severity u4)) ERR-INVALID-COMPLIANCE-SCORE)
    
    (map-set compliance-events
      { event-id: event-id }
      {
        farm-id: farm-id,
        event-type: event-type,
        event-block: block-height,
        description: description,
        severity: severity,
        resolved: false,
        resolution-block: none
      }
    )
    
    (var-set next-event-id (+ event-id u1))
    (ok event-id)
  )
)

;; Resolve compliance event
(define-public (resolve-compliance-event (event-id uint))
  (let (
    (event (unwrap! (map-get? compliance-events { event-id: event-id }) ERR-SENSOR-DATA-NOT-FOUND))
    (inspector-id tx-sender)
    (inspector (unwrap! (map-get? authorized-inspectors { inspector-id: inspector-id }) ERR-NOT-AUTHORIZED))
  )
    (asserts! (get active inspector) ERR-NOT-AUTHORIZED)
    (map-set compliance-events
      { event-id: event-id }
      (merge event {
        resolved: true,
        resolution-block: (some block-height)
      })
    )
    (ok true)
  )
)

;; Private helper function to calculate weighted compliance score
(define-private (calculate-weighted-compliance-score (current-score uint) (new-score uint) (inspection-count uint))
  (if (is-eq inspection-count u0)
    new-score
    (/ (+ (* current-score inspection-count) new-score) (+ inspection-count u1))
  )
)

;; Read-only functions

;; Get farm monitoring profile
(define-read-only (get-farm-profile (farm-id principal))
  (map-get? farm-monitoring-profiles { farm-id: farm-id })
)

;; Get inspection details
(define-read-only (get-inspection (inspection-id uint))
  (map-get? inspections { inspection-id: inspection-id })
)

;; Get sensor reading
(define-read-only (get-sensor-reading (reading-id uint))
  (map-get? sensor-readings { reading-id: reading-id })
)

;; Get compliance event
(define-read-only (get-compliance-event (event-id uint))
  (map-get? compliance-events { event-id: event-id })
)

;; Get inspector information
(define-read-only (get-inspector (inspector-id principal))
  (map-get? authorized-inspectors { inspector-id: inspector-id })
)

;; Check if inspection is due for a farm
(define-read-only (is-inspection-due (farm-id principal))
  (match (map-get? farm-monitoring-profiles { farm-id: farm-id })
    farm-profile
      (>= block-height (+ (get last-inspection-block farm-profile) (get monitoring-frequency farm-profile)))
    false
  )
)

;; Get monitoring statistics
(define-read-only (get-monitoring-stats)
  {
    total-inspections: (var-get total-inspections),
    next-inspection-id: (var-get next-inspection-id),
    next-sensor-reading-id: (var-get next-sensor-reading-id),
    next-event-id: (var-get next-event-id)
  }
)

