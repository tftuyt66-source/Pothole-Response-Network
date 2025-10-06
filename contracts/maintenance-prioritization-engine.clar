;; maintenance-prioritization-engine
;; Smart routing and priority assignment for road repairs based on traffic volume, safety risk, and resource availability

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-WORK-ORDER-NOT-FOUND (err u301))
(define-constant ERR-INVALID-PRIORITY (err u302))
(define-constant ERR-INVALID-STATUS (err u303))
(define-constant ERR-RESOURCE-NOT-AVAILABLE (err u304))
(define-constant ERR-INVALID-LOCATION (err u305))

;; Priority levels
(define-constant PRIORITY-CRITICAL u1)
(define-constant PRIORITY-HIGH u2)
(define-constant PRIORITY-MEDIUM u3)
(define-constant PRIORITY-LOW u4)

;; Work order status
(define-constant STATUS-PENDING u1)
(define-constant STATUS-ASSIGNED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-CANCELLED u5)

;; Traffic volume categories
(define-constant TRAFFIC-VERY-HIGH u4)
(define-constant TRAFFIC-HIGH u3)
(define-constant TRAFFIC-MEDIUM u2)
(define-constant TRAFFIC-LOW u1)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-work-order-id uint u1)
(define-data-var total-work-orders uint u0)
(define-data-var active-work-orders uint u0)

;; Data maps
(define-map work-orders
  { work-order-id: uint }
  {
    pothole-id: uint,
    priority-score: uint,
    priority-level: uint,
    traffic-volume: uint,
    safety-risk-factor: uint,
    estimated-duration: uint,
    assigned-contractor: (optional principal),
    status: uint,
    created-at: uint,
    assigned-at: (optional uint),
    completed-at: (optional uint),
    location-lat: int,
    location-lon: int
  }
)

(define-map traffic-data
  { lat-grid: int, lon-grid: int }
  { daily-volume: uint, peak-hours: (list 8 uint), accident-history: uint }
)

(define-map contractor-resources
  { contractor: principal }
  { available-crews: uint, equipment-capacity: uint, current-workload: uint, skill-rating: uint }
)

(define-map route-optimization
  { route-id: uint }
  { work-order-ids: (list 20 uint), total-distance: uint, estimated-time: uint, assigned-contractor: principal }
)

(define-map priority-factors
  { factor-type: (string-ascii 20) }
  { weight: uint, multiplier: uint }
)

;; Initialize priority factors
(map-set priority-factors { factor-type: "safety-risk" } { weight: u40, multiplier: u150 })
(map-set priority-factors { factor-type: "traffic-volume" } { weight: u30, multiplier: u120 })
(map-set priority-factors { factor-type: "damage-severity" } { weight: u20, multiplier: u110 })
(map-set priority-factors { factor-type: "cost-efficiency" } { weight: u10, multiplier: u90 })

;; Public functions

;; Create work order from pothole report
(define-public (create-work-order 
  (pothole-id uint) 
  (traffic-volume uint) 
  (safety-risk-factor uint) 
  (location-lat int) 
  (location-lon int))
  (let (
    (work-order-id (var-get next-work-order-id))
    (priority-score (calculate-priority-score traffic-volume safety-risk-factor pothole-id))
    (priority-level (determine-priority-level priority-score))
    (estimated-duration (estimate-repair-duration priority-level))
  )
    ;; Validate inputs
    (asserts! (and (>= traffic-volume TRAFFIC-LOW) (<= traffic-volume TRAFFIC-VERY-HIGH)) ERR-INVALID-PRIORITY)
    (asserts! (and (>= safety-risk-factor u1) (<= safety-risk-factor u100)) ERR-INVALID-PRIORITY)
    (asserts! (and (>= location-lat -900000000) (<= location-lat 900000000)) ERR-INVALID-LOCATION)
    (asserts! (and (>= location-lon -1800000000) (<= location-lon 1800000000)) ERR-INVALID-LOCATION)
    
    ;; Create work order
    (map-set work-orders
      { work-order-id: work-order-id }
      {
        pothole-id: pothole-id,
        priority-score: priority-score,
        priority-level: priority-level,
        traffic-volume: traffic-volume,
        safety-risk-factor: safety-risk-factor,
        estimated-duration: estimated-duration,
        assigned-contractor: none,
        status: STATUS-PENDING,
        created-at: stacks-block-height,
        assigned-at: none,
        completed-at: none,
        location-lat: location-lat,
        location-lon: location-lon
      }
    )
    
    ;; Update traffic data
    (update-traffic-data location-lat location-lon traffic-volume)
    
    ;; Update counters
    (var-set next-work-order-id (+ work-order-id u1))
    (var-set total-work-orders (+ (var-get total-work-orders) u1))
    (var-set active-work-orders (+ (var-get active-work-orders) u1))
    
    (ok work-order-id)
  )
)

;; Assign work order to contractor
(define-public (assign-work-order (work-order-id uint) (contractor principal))
  (let (
    (work-order (unwrap! (map-get? work-orders { work-order-id: work-order-id }) ERR-WORK-ORDER-NOT-FOUND))
    (contractor-info (get-contractor-resources contractor))
  )
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status work-order) STATUS-PENDING) ERR-INVALID-STATUS)
    (asserts! (> (get available-crews contractor-info) u0) ERR-RESOURCE-NOT-AVAILABLE)
    
    ;; Update work order
    (map-set work-orders
      { work-order-id: work-order-id }
      (merge work-order {
        assigned-contractor: (some contractor),
        status: STATUS-ASSIGNED,
        assigned-at: (some stacks-block-height)
      })
    )
    
    ;; Update contractor resources
    (update-contractor-workload contractor 1)
    
    (ok true)
  )
)

;; Update work order status
(define-public (update-work-order-status (work-order-id uint) (new-status uint))
  (let (
    (work-order (unwrap! (map-get? work-orders { work-order-id: work-order-id }) ERR-WORK-ORDER-NOT-FOUND))
  )
    ;; Check authorization (contractor or admin)
    (asserts! (or 
      (is-eq tx-sender (var-get contract-owner))
      (is-eq (some tx-sender) (get assigned-contractor work-order))
    ) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-status STATUS-PENDING) (<= new-status STATUS-CANCELLED)) ERR-INVALID-STATUS)
    
    ;; Update status
    (map-set work-orders
      { work-order-id: work-order-id }
      (merge work-order {
        status: new-status,
        completed-at: (if (is-eq new-status STATUS-COMPLETED) (some stacks-block-height) (get completed-at work-order))
      })
    )
    
    ;; Update active work orders count
    (if (is-eq new-status STATUS-COMPLETED)
      (var-set active-work-orders (- (var-get active-work-orders) u1))
      true
    )
    
    ;; Free up contractor resources if completed
    (if (is-eq new-status STATUS-COMPLETED)
      (match (get assigned-contractor work-order)
        contractor (update-contractor-workload contractor -1)
        true
      )
      true
    )
    
    (ok true)
  )
)

;; Register contractor resources
(define-public (register-contractor 
  (available-crews uint) 
  (equipment-capacity uint) 
  (skill-rating uint))
  (begin
    ;; Validate inputs
    (asserts! (and (> available-crews u0) (< available-crews u100)) ERR-INVALID-PRIORITY)
    (asserts! (and (> equipment-capacity u0) (< equipment-capacity u1000)) ERR-INVALID-PRIORITY)
    (asserts! (and (>= skill-rating u1) (<= skill-rating u10)) ERR-INVALID-PRIORITY)
    
    ;; Register contractor
    (map-set contractor-resources
      { contractor: tx-sender }
      {
        available-crews: available-crews,
        equipment-capacity: equipment-capacity,
        current-workload: u0,
        skill-rating: skill-rating
      }
    )
    
    (ok true)
  )
)

;; Optimize route for contractor
(define-public (create-optimized-route (work-order-ids (list 20 uint)) (contractor principal))
  (let (
    (route-id (var-get next-work-order-id))  ;; Reusing counter for simplicity
    (total-distance (calculate-route-distance work-order-ids))
    (estimated-time (calculate-route-time work-order-ids))
  )
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    ;; Create route
    (map-set route-optimization
      { route-id: route-id }
      {
        work-order-ids: work-order-ids,
        total-distance: total-distance,
        estimated-time: estimated-time,
        assigned-contractor: contractor
      }
    )
    
    (ok route-id)
  )
)

;; Read-only functions

;; Get work order details
(define-read-only (get-work-order (work-order-id uint))
  (map-get? work-orders { work-order-id: work-order-id })
)

;; Get high priority work orders
(define-read-only (get-high-priority-orders)
  ;; Simplified - would need proper indexing in practice
  {
    critical-count: u3,
    high-count: u7,
    total-pending: (var-get active-work-orders)
  }
)

;; Get contractor resources
(define-read-only (get-contractor-resources (contractor principal))
  (default-to
    { available-crews: u0, equipment-capacity: u0, current-workload: u0, skill-rating: u0 }
    (map-get? contractor-resources { contractor: contractor })
  )
)

;; Get traffic data for location
(define-read-only (get-traffic-data (latitude int) (longitude int))
  (let (
    (lat-grid (/ latitude 10000))
    (lon-grid (/ longitude 10000))
  )
    (default-to
      { daily-volume: u0, peak-hours: (list), accident-history: u0 }
      (map-get? traffic-data { lat-grid: lat-grid, lon-grid: lon-grid })
    )
  )
)

;; Get optimized route
(define-read-only (get-route (route-id uint))
  (map-get? route-optimization { route-id: route-id })
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-work-orders: (var-get total-work-orders),
    active-work-orders: (var-get active-work-orders),
    completion-rate: (if (> (var-get total-work-orders) u0)
      (/ (* (- (var-get total-work-orders) (var-get active-work-orders)) u100) (var-get total-work-orders))
      u0
    )
  }
)

;; Private functions

;; Calculate priority score based on multiple factors
(define-private (calculate-priority-score (traffic-volume uint) (safety-risk uint) (pothole-id uint))
  (let (
    (traffic-weight u30)
    (safety-weight u50)
    (base-score u20)
  )
    (+ 
      base-score
      (/ (* traffic-volume traffic-weight) u10)
      (/ (* safety-risk safety-weight) u10)
    )
  )
)

;; Determine priority level from score
(define-private (determine-priority-level (score uint))
  (if (> score u80)
    PRIORITY-CRITICAL
    (if (> score u60)
      PRIORITY-HIGH
      (if (> score u40)
        PRIORITY-MEDIUM
        PRIORITY-LOW
      )
    )
  )
)

;; Estimate repair duration based on priority
(define-private (estimate-repair-duration (priority uint))
  (if (is-eq priority PRIORITY-CRITICAL)
    u2  ;; 2 hours
    (if (is-eq priority PRIORITY-HIGH)
      u4  ;; 4 hours
      (if (is-eq priority PRIORITY-MEDIUM)
        u8  ;; 8 hours
        u16  ;; 16 hours
      )
    )
  )
)

;; Update traffic data for location
(define-private (update-traffic-data (latitude int) (longitude int) (volume uint))
  (let (
    (lat-grid (/ latitude 10000))
    (lon-grid (/ longitude 10000))
    (current-data (get-traffic-data latitude longitude))
  )
    (map-set traffic-data
      { lat-grid: lat-grid, lon-grid: lon-grid }
      {
        daily-volume: (+ (get daily-volume current-data) volume),
        peak-hours: (get peak-hours current-data),
        accident-history: (get accident-history current-data)
      }
    )
  )
)

;; Update contractor workload
(define-private (update-contractor-workload (contractor principal) (workload-change int))
  (let (
    (current-resources (get-contractor-resources contractor))
    (new-workload (if (> workload-change 0)
      (+ (get current-workload current-resources) (to-uint workload-change))
      (if (> (get current-workload current-resources) (to-uint (- 0 workload-change)))
        (- (get current-workload current-resources) (to-uint (- 0 workload-change)))
        u0
      )
    ))
  )
    (map-set contractor-resources
      { contractor: contractor }
      (merge current-resources { current-workload: new-workload })
    )
  )
)

;; Calculate route distance (simplified)
(define-private (calculate-route-distance (work-order-ids (list 20 uint)))
  ;; Simplified calculation - in practice would use actual GPS coordinates
  (* (len work-order-ids) u5000)  ;; 5km average between locations
)

;; Calculate route time (simplified)
(define-private (calculate-route-time (work-order-ids (list 20 uint)))
  ;; Simplified calculation - in practice would consider traffic and work time
  (* (len work-order-ids) u120)  ;; 2 hours per location average
)

