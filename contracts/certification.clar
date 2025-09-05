
;; title: Sustainable Agriculture Certification Contract
;; version: 1.0.0
;; summary: Manages farmer registration, practice claims, validator network, and certificate issuance
;; description: Core certification contract for verifying and certifying sustainable agricultural practices

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-FARMER-EXISTS (err u101))
(define-constant ERR-FARMER-NOT-FOUND (err u102))
(define-constant ERR-VALIDATOR-NOT-FOUND (err u103))
(define-constant ERR-INVALID-CERTIFICATION (err u104))
(define-constant ERR-CERTIFICATE-EXPIRED (err u105))
(define-constant ERR-CLAIM-NOT-FOUND (err u106))
(define-constant ERR-ALREADY-VALIDATED (err u107))
(define-constant ERR-INVALID-PRACTICE-TYPE (err u108))
(define-constant ERR-CERTIFICATE-NOT-FOUND (err u109))

;; Practice types constants
(define-constant ORGANIC u1)
(define-constant REGENERATIVE u2)
(define-constant CARBON-NEUTRAL u3)
(define-constant WATER-EFFICIENT u4)
(define-constant BIODIVERSITY-FRIENDLY u5)

;; Certificate validity period (blocks)
(define-constant CERTIFICATE-VALIDITY-PERIOD u52560) ;; ~1 year

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Data maps for farmer information
(define-map farmers
  { farmer-id: principal }
  {
    name: (string-ascii 100),
    farm-location: (string-ascii 200),
    farm-size: uint,
    registration-block: uint,
    active: bool,
    total-certifications: uint
  }
)

;; Data maps for validator information
(define-map validators
  { validator-id: principal }
  {
    name: (string-ascii 100),
    expertise-areas: (list 5 uint),
    certifications-validated: uint,
    reputation-score: uint,
    active: bool,
    registration-block: uint
  }
)

;; Data maps for practice claims
(define-map practice-claims
  { claim-id: uint }
  {
    farmer-id: principal,
    practice-type: uint,
    description: (string-ascii 500),
    evidence-hash: (string-ascii 64),
    submission-block: uint,
    validated: bool,
    validator-id: (optional principal),
    validation-block: (optional uint)
  }
)

;; Data maps for certificates
(define-map certificates
  { certificate-id: uint }
  {
    farmer-id: principal,
    practice-type: uint,
    issue-block: uint,
    expiry-block: uint,
    validator-id: principal,
    active: bool,
    ipfs-hash: (string-ascii 64)
  }
)

;; Counter variables
(define-data-var next-claim-id uint u1)
(define-data-var next-certificate-id uint u1)
(define-data-var total-farmers uint u0)
(define-data-var total-validators uint u0)

;; Register a new farmer
(define-public (register-farmer (name (string-ascii 100)) (farm-location (string-ascii 200)) (farm-size uint))
  (let (
    (farmer-id tx-sender)
  )
    (asserts! (is-none (map-get? farmers { farmer-id: farmer-id })) ERR-FARMER-EXISTS)
    (map-set farmers 
      { farmer-id: farmer-id }
      {
        name: name,
        farm-location: farm-location,
        farm-size: farm-size,
        registration-block: block-height,
        active: true,
        total-certifications: u0
      }
    )
    (var-set total-farmers (+ (var-get total-farmers) u1))
    (ok farmer-id)
  )
)

;; Register a new validator (only contract owner can add validators)
(define-public (register-validator (validator-id principal) (name (string-ascii 100)) (expertise-areas (list 5 uint)))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? validators { validator-id: validator-id })) ERR-FARMER-EXISTS)
    (map-set validators 
      { validator-id: validator-id }
      {
        name: name,
        expertise-areas: expertise-areas,
        certifications-validated: u0,
        reputation-score: u100, ;; Start with base score
        active: true,
        registration-block: block-height
      }
    )
    (var-set total-validators (+ (var-get total-validators) u1))
    (ok validator-id)
  )
)

;; Submit a practice claim for certification
(define-public (submit-practice-claim (practice-type uint) (description (string-ascii 500)) (evidence-hash (string-ascii 64)))
  (let (
    (claim-id (var-get next-claim-id))
    (farmer-id tx-sender)
  )
    ;; Verify farmer is registered
    (asserts! (is-some (map-get? farmers { farmer-id: farmer-id })) ERR-FARMER-NOT-FOUND)
    ;; Verify valid practice type
    (asserts! (and (>= practice-type u1) (<= practice-type u5)) ERR-INVALID-PRACTICE-TYPE)
    
    (map-set practice-claims
      { claim-id: claim-id }
      {
        farmer-id: farmer-id,
        practice-type: practice-type,
        description: description,
        evidence-hash: evidence-hash,
        submission-block: block-height,
        validated: false,
        validator-id: none,
        validation-block: none
      }
    )
    (var-set next-claim-id (+ claim-id u1))
    (ok claim-id)
  )
)

;; Validate a practice claim (only validators can do this)
(define-public (validate-claim (claim-id uint) (approved bool))
  (let (
    (validator-id tx-sender)
    (claim (unwrap! (map-get? practice-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
    (validator (unwrap! (map-get? validators { validator-id: validator-id }) ERR-VALIDATOR-NOT-FOUND))
  )
    ;; Verify validator is active
    (asserts! (get active validator) ERR-NOT-AUTHORIZED)
    ;; Verify claim hasn't been validated yet
    (asserts! (not (get validated claim)) ERR-ALREADY-VALIDATED)
    
    ;; Update claim with validation
    (map-set practice-claims
      { claim-id: claim-id }
      (merge claim {
        validated: true,
        validator-id: (some validator-id),
        validation-block: (some block-height)
      })
    )
    
    ;; Update validator stats
    (map-set validators
      { validator-id: validator-id }
      (merge validator {
        certifications-validated: (+ (get certifications-validated validator) u1)
      })
    )
    
    ;; If approved, issue certificate
    (if approved
      (begin
        (try! (issue-certificate (get farmer-id claim) (get practice-type claim) validator-id))
        (ok true)
      )
      (ok false)
    )
  )
)

;; Issue a certificate (internal function)
(define-private (issue-certificate (farmer-id principal) (practice-type uint) (validator-id principal))
  (let (
    (certificate-id (var-get next-certificate-id))
    (farmer (unwrap! (map-get? farmers { farmer-id: farmer-id }) ERR-FARMER-NOT-FOUND))
    (issue-block block-height)
    (expiry-block (+ block-height CERTIFICATE-VALIDITY-PERIOD))
  )
    (map-set certificates
      { certificate-id: certificate-id }
      {
        farmer-id: farmer-id,
        practice-type: practice-type,
        issue-block: issue-block,
        expiry-block: expiry-block,
        validator-id: validator-id,
        active: true,
        ipfs-hash: "" ;; To be updated with IPFS hash of certificate document
      }
    )
    
    ;; Update farmer's certification count
    (map-set farmers
      { farmer-id: farmer-id }
      (merge farmer {
        total-certifications: (+ (get total-certifications farmer) u1)
      })
    )
    
    (var-set next-certificate-id (+ certificate-id u1))
    (ok certificate-id)
  )
)

;; Update certificate IPFS hash (only contract owner)
(define-public (update-certificate-ipfs (certificate-id uint) (ipfs-hash (string-ascii 64)))
  (let (
    (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { ipfs-hash: ipfs-hash })
    )
    (ok true)
  )
)

;; Revoke a certificate (only contract owner or validator who issued it)
(define-public (revoke-certificate (certificate-id uint))
  (let (
    (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
  )
    (asserts! (or 
      (is-eq tx-sender (var-get contract-owner))
      (is-eq tx-sender (get validator-id certificate))
    ) ERR-NOT-AUTHORIZED)
    
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { active: false })
    )
    (ok true)
  )
)

;; Read-only functions

;; Get farmer information
(define-read-only (get-farmer (farmer-id principal))
  (map-get? farmers { farmer-id: farmer-id })
)

;; Get validator information
(define-read-only (get-validator (validator-id principal))
  (map-get? validators { validator-id: validator-id })
)

;; Get practice claim information
(define-read-only (get-claim (claim-id uint))
  (map-get? practice-claims { claim-id: claim-id })
)

;; Get certificate information
(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

;; Check if certificate is valid (not expired and active)
(define-read-only (is-certificate-valid (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    certificate
      (and 
        (get active certificate)
        (< block-height (get expiry-block certificate))
      )
    false
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-farmers: (var-get total-farmers),
    total-validators: (var-get total-validators),
    next-claim-id: (var-get next-claim-id),
    next-certificate-id: (var-get next-certificate-id)
  }
)

