;; road-condition-registry
;; Comprehensive database of road conditions, pothole locations, severity ratings, and repair history

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-POTHOLE-NOT-FOUND (err u101))
(define-constant ERR-INVALID-SEVERITY (err u102))
(define-constant ERR-INVALID-LOCATION (err u103))
(define-constant ERR-ALREADY-RESOLVED (err u104))
(define-constant ERR-INVALID-STATUS (err u105))

;; Status constants
(define-constant STATUS-REPORTED u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-RESOLVED u4)

;; Severity constants
(define-constant SEVERITY-LOW u1)
(define-constant SEVERITY-MEDIUM u2)
(define-constant SEVERITY-HIGH u3)
(define-constant SEVERITY-CRITICAL u4)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-pothole-id uint u1)
(define-data-var total-potholes uint u0)
(define-data-var total-resolved uint u0)

;; Data maps
(define-map potholes
  { pothole-id: uint }
  {
    reporter: principal,
    latitude: int,
    longitude: int,
    severity: uint,
    status: uint,
    description: (string-ascii 500),
    reported-at: uint,
    verified-at: (optional uint),
    resolved-at: (optional uint),
    repair-cost: (optional uint),
    assigned-contractor: (optional principal)
  }
)

(define-map location-index
  { lat-grid: int, lon-grid: int }
  { pothole-ids: (list 100 uint) }
)

(define-map reporter-stats
  { reporter: principal }
  { total-reports: uint, verified-reports: uint, reputation-score: uint }
)

(define-map road-segments
  { segment-id: (string-ascii 50) }
  { pothole-count: uint, average-severity: uint, last-maintenance: (optional uint) }
)

;; Public functions

;; Report a new pothole
(define-public (report-pothole (latitude int) (longitude int) (severity uint) (description (string-ascii 500)))
  (let (
    (pothole-id (var-get next-pothole-id))
    (reporter tx-sender)
    (current-block-height stacks-block-height)
  )
    ;; Validate inputs
    (asserts! (and (>= latitude -900000000) (<= latitude 900000000)) ERR-INVALID-LOCATION)
    (asserts! (and (>= longitude -1800000000) (<= longitude 1800000000)) ERR-INVALID-LOCATION)
    (asserts! (and (>= severity SEVERITY-LOW) (<= severity SEVERITY-CRITICAL)) ERR-INVALID-SEVERITY)
    
    ;; Create pothole record
    (map-set potholes
      { pothole-id: pothole-id }
      {
        reporter: reporter,
        latitude: latitude,
        longitude: longitude,
        severity: severity,
        status: STATUS-REPORTED,
        description: description,
        reported-at: current-block-height,
        verified-at: none,
        resolved-at: none,
        repair-cost: none,
        assigned-contractor: none
      }
    )
    
    ;; Update location index
    (update-location-index latitude longitude pothole-id)
    
    ;; Update reporter stats
    (update-reporter-stats reporter)
    
    ;; Update counters
    (var-set next-pothole-id (+ pothole-id u1))
    (var-set total-potholes (+ (var-get total-potholes) u1))
    
    (ok pothole-id)
  )
)

;; Verify a reported pothole (only contract owner or authorized verifiers)
(define-public (verify-pothole (pothole-id uint) (verified-severity uint))
  (let (
    (pothole (unwrap! (map-get? potholes { pothole-id: pothole-id }) ERR-POTHOLE-NOT-FOUND))
  )
    ;; Check authorization (simplified - in practice, would have verifier roles)
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= verified-severity SEVERITY-LOW) (<= verified-severity SEVERITY-CRITICAL)) ERR-INVALID-SEVERITY)
    (asserts! (is-eq (get status pothole) STATUS-REPORTED) ERR-INVALID-STATUS)
    
    ;; Update pothole status
    (map-set potholes
      { pothole-id: pothole-id }
      (merge pothole {
        severity: verified-severity,
        status: STATUS-VERIFIED,
        verified-at: (some stacks-block-height)
      })
    )
    
    ;; Update reporter reputation if verified
    (update-reporter-reputation (get reporter pothole))
    
    (ok true)
  )
)

;; Update pothole status
(define-public (update-pothole-status (pothole-id uint) (new-status uint))
  (let (
    (pothole (unwrap! (map-get? potholes { pothole-id: pothole-id }) ERR-POTHOLE-NOT-FOUND))
  )
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-status STATUS-REPORTED) (<= new-status STATUS-RESOLVED)) ERR-INVALID-STATUS)
    
    ;; Update status
    (map-set potholes
      { pothole-id: pothole-id }
      (merge pothole {
        status: new-status,
        resolved-at: (if (is-eq new-status STATUS-RESOLVED) (some stacks-block-height) (get resolved-at pothole))
      })
    )
    
    ;; Update resolved counter
    (if (is-eq new-status STATUS-RESOLVED)
      (var-set total-resolved (+ (var-get total-resolved) u1))
      true
    )
    
    (ok true)
  )
)

;; Assign contractor to pothole
(define-public (assign-contractor (pothole-id uint) (contractor principal))
  (let (
    (pothole (unwrap! (map-get? potholes { pothole-id: pothole-id }) ERR-POTHOLE-NOT-FOUND))
  )
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status pothole) STATUS-RESOLVED)) ERR-ALREADY-RESOLVED)
    
    ;; Assign contractor
    (map-set potholes
      { pothole-id: pothole-id }
      (merge pothole {
        assigned-contractor: (some contractor)
      })
    )
    
    (ok true)
  )
)

;; Set repair cost
(define-public (set-repair-cost (pothole-id uint) (cost uint))
  (let (
    (pothole (unwrap! (map-get? potholes { pothole-id: pothole-id }) ERR-POTHOLE-NOT-FOUND))
  )
    ;; Check authorization (contractor or owner)
    (asserts! (or 
      (is-eq tx-sender (var-get contract-owner))
      (is-eq (some tx-sender) (get assigned-contractor pothole))
    ) ERR-NOT-AUTHORIZED)
    
    ;; Set repair cost
    (map-set potholes
      { pothole-id: pothole-id }
      (merge pothole {
        repair-cost: (some cost)
      })
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get pothole details
(define-read-only (get-pothole (pothole-id uint))
  (map-get? potholes { pothole-id: pothole-id })
)

;; Get potholes in location area
(define-read-only (get-potholes-by-location (latitude int) (longitude int))
  (let (
    (lat-grid (/ latitude 10000))  ;; Grid size approximately 1km
    (lon-grid (/ longitude 10000))
  )
    (default-to 
      { pothole-ids: (list) }
      (map-get? location-index { lat-grid: lat-grid, lon-grid: lon-grid })
    )
  )
)

;; Get reporter statistics
(define-read-only (get-reporter-stats (reporter principal))
  (default-to
    { total-reports: u0, verified-reports: u0, reputation-score: u0 }
    (map-get? reporter-stats { reporter: reporter })
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-potholes: (var-get total-potholes),
    total-resolved: (var-get total-resolved),
    resolution-rate: (if (> (var-get total-potholes) u0)
      (/ (* (var-get total-resolved) u100) (var-get total-potholes))
      u0
    )
  }
)

;; Get potholes by severity
(define-read-only (get-high-priority-count)
  ;; This is a simplified version - in practice would iterate through all potholes
  ;; For demo purposes, returning a mock count
  { critical: u5, high: u12, medium: u23, low: u8 }
)

;; Get road segment info
(define-read-only (get-road-segment (segment-id (string-ascii 50)))
  (map-get? road-segments { segment-id: segment-id })
)

;; Private functions

;; Update location index
(define-private (update-location-index (latitude int) (longitude int) (pothole-id uint))
  (let (
    (lat-grid (/ latitude 10000))
    (lon-grid (/ longitude 10000))
    (current-list (get pothole-ids (default-to { pothole-ids: (list) } 
      (map-get? location-index { lat-grid: lat-grid, lon-grid: lon-grid }))))
  )
    (map-set location-index
      { lat-grid: lat-grid, lon-grid: lon-grid }
      { pothole-ids: (unwrap! (as-max-len? (append current-list pothole-id) u100) false) }
    )
  )
)

;; Update reporter statistics
(define-private (update-reporter-stats (reporter principal))
  (let (
    (current-stats (get-reporter-stats reporter))
  )
    (map-set reporter-stats
      { reporter: reporter }
      {
        total-reports: (+ (get total-reports current-stats) u1),
        verified-reports: (get verified-reports current-stats),
        reputation-score: (get reputation-score current-stats)
      }
    )
  )
)

;; Update reporter reputation when pothole is verified
(define-private (update-reporter-reputation (reporter principal))
  (let (
    (current-stats (get-reporter-stats reporter))
  )
    (map-set reporter-stats
      { reporter: reporter }
      {
        total-reports: (get total-reports current-stats),
        verified-reports: (+ (get verified-reports current-stats) u1),
        reputation-score: (+ (get reputation-score current-stats) u10)
      }
    )
  )
)

