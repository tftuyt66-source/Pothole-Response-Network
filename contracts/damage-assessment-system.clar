;; damage-assessment-system
;; AI-powered analysis of road damage reports with severity classification and repair cost estimation

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ASSESSMENT-NOT-FOUND (err u201))
(define-constant ERR-INVALID-DAMAGE-TYPE (err u202))
(define-constant ERR-INVALID-COST (err u203))
(define-constant ERR-INVALID-CONFIDENCE (err u204))
(define-constant ERR-ALREADY-ASSESSED (err u205))

;; Damage type constants
(define-constant DAMAGE-SURFACE-CRACK u1)
(define-constant DAMAGE-POTHOLE u2)
(define-constant DAMAGE-ALLIGATOR-CRACK u3)
(define-constant DAMAGE-RUTTING u4)
(define-constant DAMAGE-PATCHING u5)

;; Assessment confidence levels
(define-constant CONFIDENCE-LOW u1)
(define-constant CONFIDENCE-MEDIUM u2)
(define-constant CONFIDENCE-HIGH u3)
(define-constant CONFIDENCE-VERY-HIGH u4)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-assessment-id uint u1)
(define-data-var total-assessments uint u0)
(define-data-var ai-model-version (string-ascii 20) "v2.1.0")

;; Data maps
(define-map damage-assessments
  { assessment-id: uint }
  {
    damage-report-id: uint,
    assessor: principal,
    damage-type: uint,
    severity-score: uint,
    confidence-level: uint,
    estimated-repair-cost: uint,
    assessment-timestamp: uint,
    ai-model-used: (string-ascii 20),
    metadata-hash: (string-ascii 64),
    validation-status: uint
  }
)

(define-map cost-estimation-factors
  { damage-type: uint, severity: uint }
  { base-cost: uint, complexity-multiplier: uint, material-cost: uint }
)

(define-map assessor-credentials
  { assessor: principal }
  { certification-level: uint, total-assessments: uint, accuracy-rating: uint }
)

(define-map validation-records
  { assessment-id: uint }
  { validator: principal, validation-result: uint, validation-notes: (string-ascii 200) }
)

(define-map ai-model-metrics
  { model-version: (string-ascii 20) }
  { accuracy-rate: uint, total-predictions: uint, last-updated: uint }
)

;; Initialize cost estimation factors
(map-set cost-estimation-factors
  { damage-type: DAMAGE-SURFACE-CRACK, severity: u1 }
  { base-cost: u50000, complexity-multiplier: u100, material-cost: u10000 })
(map-set cost-estimation-factors
  { damage-type: DAMAGE-POTHOLE, severity: u2 }
  { base-cost: u150000, complexity-multiplier: u120, material-cost: u30000 })
(map-set cost-estimation-factors
  { damage-type: DAMAGE-ALLIGATOR-CRACK, severity: u3 }
  { base-cost: u300000, complexity-multiplier: u150, material-cost: u80000 })

;; Public functions

;; Submit damage assessment
(define-public (submit-assessment 
  (damage-report-id uint) 
  (damage-type uint) 
  (severity-score uint) 
  (metadata-hash (string-ascii 64)))
  (let (
    (assessment-id (var-get next-assessment-id))
    (assessor tx-sender)
    (current-time stacks-block-height)
    (confidence-level (calculate-confidence severity-score damage-type))
    (estimated-cost (calculate-repair-cost damage-type severity-score))
  )
    ;; Validate inputs
    (asserts! (and (>= damage-type DAMAGE-SURFACE-CRACK) (<= damage-type DAMAGE-PATCHING)) ERR-INVALID-DAMAGE-TYPE)
    (asserts! (and (>= severity-score u1) (<= severity-score u100)) ERR-INVALID-DAMAGE-TYPE)
    
    ;; Create assessment record
    (map-set damage-assessments
      { assessment-id: assessment-id }
      {
        damage-report-id: damage-report-id,
        assessor: assessor,
        damage-type: damage-type,
        severity-score: severity-score,
        confidence-level: confidence-level,
        estimated-repair-cost: estimated-cost,
        assessment-timestamp: current-time,
        ai-model-used: (var-get ai-model-version),
        metadata-hash: metadata-hash,
        validation-status: u0
      }
    )
    
    ;; Update assessor credentials
    (update-assessor-stats assessor)
    
    ;; Update counters
    (var-set next-assessment-id (+ assessment-id u1))
    (var-set total-assessments (+ (var-get total-assessments) u1))
    
    (ok assessment-id)
  )
)

;; Validate assessment (for human validators)
(define-public (validate-assessment (assessment-id uint) (validation-result uint) (notes (string-ascii 200)))
  (let (
    (assessment (unwrap! (map-get? damage-assessments { assessment-id: assessment-id }) ERR-ASSESSMENT-NOT-FOUND))
  )
    ;; Check if caller is authorized validator (simplified)
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= validation-result u0) (<= validation-result u2)) ERR-INVALID-DAMAGE-TYPE)
    
    ;; Record validation
    (map-set validation-records
      { assessment-id: assessment-id }
      {
        validator: tx-sender,
        validation-result: validation-result,
        validation-notes: notes
      }
    )
    
    ;; Update assessment validation status
    (map-set damage-assessments
      { assessment-id: assessment-id }
      (merge assessment { validation-status: validation-result })
    )
    
    (ok true)
  )
)

;; Update cost estimation factors (admin only)
(define-public (update-cost-factors 
  (damage-type uint) 
  (severity uint) 
  (base-cost uint) 
  (complexity-multiplier uint) 
  (material-cost uint))
  (begin
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= damage-type DAMAGE-SURFACE-CRACK) (<= damage-type DAMAGE-PATCHING)) ERR-INVALID-DAMAGE-TYPE)
    
    ;; Update cost factors
    (map-set cost-estimation-factors
      { damage-type: damage-type, severity: severity }
      {
        base-cost: base-cost,
        complexity-multiplier: complexity-multiplier,
        material-cost: material-cost
      }
    )
    
    (ok true)
  )
)

;; Update AI model version
(define-public (update-ai-model (new-version (string-ascii 20)) (accuracy-rate uint))
  (begin
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    ;; Update model version
    (var-set ai-model-version new-version)
    
    ;; Record model metrics
    (map-set ai-model-metrics
      { model-version: new-version }
      {
        accuracy-rate: accuracy-rate,
        total-predictions: u0,
        last-updated: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get assessment details
(define-read-only (get-assessment (assessment-id uint))
  (map-get? damage-assessments { assessment-id: assessment-id })
)

;; Get assessments by damage report
(define-read-only (get-assessments-by-report (damage-report-id uint))
  ;; Simplified version - in practice would need indexing
  { assessment-count: u1, latest-assessment-id: u1 }
)

;; Get cost estimation for damage type and severity
(define-read-only (get-cost-estimate (damage-type uint) (severity-score uint))
  (calculate-repair-cost damage-type severity-score)
)

;; Get assessor credentials
(define-read-only (get-assessor-credentials (assessor principal))
  (default-to
    { certification-level: u0, total-assessments: u0, accuracy-rating: u0 }
    (map-get? assessor-credentials { assessor: assessor })
  )
)

;; Get validation record
(define-read-only (get-validation-record (assessment-id uint))
  (map-get? validation-records { assessment-id: assessment-id })
)

;; Get AI model metrics
(define-read-only (get-model-metrics (model-version (string-ascii 20)))
  (map-get? ai-model-metrics { model-version: model-version })
)

;; Get assessment statistics
(define-read-only (get-assessment-stats)
  {
    total-assessments: (var-get total-assessments),
    current-model-version: (var-get ai-model-version),
    average-confidence: u85  ;; Mock value
  }
)

;; Private functions

;; Calculate confidence level based on severity and damage type
(define-private (calculate-confidence (severity uint) (damage-type uint))
  (if (> severity u80)
    CONFIDENCE-VERY-HIGH
    (if (> severity u60)
      CONFIDENCE-HIGH
      (if (> severity u40)
        CONFIDENCE-MEDIUM
        CONFIDENCE-LOW
      )
    )
  )
)

;; Calculate repair cost based on damage type and severity
(define-private (calculate-repair-cost (damage-type uint) (severity uint))
  (let (
    (cost-factors (default-to 
      { base-cost: u100000, complexity-multiplier: u100, material-cost: u20000 }
      (map-get? cost-estimation-factors { damage-type: damage-type, severity: (normalize-severity severity) })))
  )
    (+ 
      (get base-cost cost-factors)
      (/ (* (get base-cost cost-factors) (* severity (get complexity-multiplier cost-factors))) u10000)
      (get material-cost cost-factors)
    )
  )
)

;; Normalize severity score to categories (1-4)
(define-private (normalize-severity (severity uint))
  (if (> severity u75)
    u4
    (if (> severity u50)
      u3
      (if (> severity u25)
        u2
        u1
      )
    )
  )
)

;; Update assessor statistics
(define-private (update-assessor-stats (assessor principal))
  (let (
    (current-creds (get-assessor-credentials assessor))
  )
    (map-set assessor-credentials
      { assessor: assessor }
      {
        certification-level: (get certification-level current-creds),
        total-assessments: (+ (get total-assessments current-creds) u1),
        accuracy-rating: (get accuracy-rating current-creds)
      }
    )
  )
)

