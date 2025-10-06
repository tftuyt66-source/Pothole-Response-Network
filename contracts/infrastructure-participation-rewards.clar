;; infrastructure-participation-rewards
;; Token rewards for reporting potholes, providing repair updates, and contributing to road safety campaigns

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-INSUFFICIENT-BALANCE (err u401))
(define-constant ERR-INVALID-AMOUNT (err u402))
(define-constant ERR-REWARD-ALREADY-CLAIMED (err u403))
(define-constant ERR-INVALID-ACTION-TYPE (err u404))
(define-constant ERR-MILESTONE-NOT-REACHED (err u405))

;; Reward action types
(define-constant ACTION-REPORT-POTHOLE u1)
(define-constant ACTION-VERIFY-REPORT u2)
(define-constant ACTION-UPDATE-REPAIR u3)
(define-constant ACTION-SAFETY-CAMPAIGN u4)
(define-constant ACTION-MILESTONE-REACHED u5)

;; Milestone levels
(define-constant MILESTONE-BRONZE u1)
(define-constant MILESTONE-SILVER u2)
(define-constant MILESTONE-GOLD u3)
(define-constant MILESTONE-PLATINUM u4)

;; Token constants
(define-constant TOKEN-NAME "Infrastructure Token")
(define-constant TOKEN-SYMBOL "INFRA")
(define-constant TOKEN-DECIMALS u6)
(define-constant TOTAL-SUPPLY u100000000000000)  ;; 100M tokens with 6 decimals

;; Define fungible token
(define-fungible-token infrastructure-token TOTAL-SUPPLY)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var reward-pool uint u50000000000000)  ;; 50M tokens for rewards
(define-data-var total-rewards-distributed uint u0)
(define-data-var reward-multiplier uint u100)  ;; Base multiplier (1.0x)

;; Data maps
(define-map reward-rates
  { action-type: uint }
  { base-reward: uint, bonus-multiplier: uint, max-daily: uint }
)

(define-map participant-stats
  { participant: principal }
  {
    total-reports: uint,
    verified-reports: uint,
    total-rewards: uint,
    reputation-level: uint,
    last-activity: uint,
    milestone-level: uint
  }
)

(define-map daily-activity
  { participant: principal, date: uint }
  { reports-count: uint, rewards-earned: uint }
)

(define-map reward-claims
  { claim-id: uint }
  {
    participant: principal,
    action-type: uint,
    reward-amount: uint,
    claimed-at: uint,
    reference-id: uint
  }
)

(define-map milestone-rewards
  { milestone-level: uint }
  { required-reports: uint, reward-amount: uint, badge-name: (string-ascii 50) }
)

(define-map safety-campaigns
  { campaign-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    reward-per-participant: uint,
    max-participants: uint,
    current-participants: uint,
    start-block: uint,
    end-block: uint,
    status: uint
  }
)

;; Initialize reward rates
(map-set reward-rates
  { action-type: ACTION-REPORT-POTHOLE }
  { base-reward: u10000000, bonus-multiplier: u110, max-daily: u100000000 })  ;; 10 tokens base
(map-set reward-rates
  { action-type: ACTION-VERIFY-REPORT }
  { base-reward: u5000000, bonus-multiplier: u120, max-daily: u50000000 })   ;; 5 tokens base
(map-set reward-rates
  { action-type: ACTION-UPDATE-REPAIR }
  { base-reward: u15000000, bonus-multiplier: u100, max-daily: u150000000 }) ;; 15 tokens base
(map-set reward-rates
  { action-type: ACTION-SAFETY-CAMPAIGN }
  { base-reward: u25000000, bonus-multiplier: u100, max-daily: u200000000 }) ;; 25 tokens base

;; Initialize milestone rewards
(map-set milestone-rewards
  { milestone-level: MILESTONE-BRONZE }
  { required-reports: u10, reward-amount: u100000000, badge-name: "Bronze Contributor" })
(map-set milestone-rewards
  { milestone-level: MILESTONE-SILVER }
  { required-reports: u25, reward-amount: u250000000, badge-name: "Silver Guardian" })
(map-set milestone-rewards
  { milestone-level: MILESTONE-GOLD }
  { required-reports: u50, reward-amount: u500000000, badge-name: "Gold Protector" })
(map-set milestone-rewards
  { milestone-level: MILESTONE-PLATINUM }
  { required-reports: u100, reward-amount: u1000000000, badge-name: "Platinum Champion" })

;; Public functions

;; Award tokens for participation
(define-public (award-participation-tokens (participant principal) (action-type uint) (reference-id uint))
  (let (
    (reward-info (unwrap! (map-get? reward-rates { action-type: action-type }) ERR-INVALID-ACTION-TYPE))
    (participant-data (get-participant-stats participant))
    (reputation-bonus (calculate-reputation-bonus (get reputation-level participant-data)))
    (base-reward (get base-reward reward-info))
    (final-reward (/ (* base-reward reputation-bonus) u100))
    (today (/ stacks-block-height u144))  ;; Approximate blocks per day
    (daily-data (get-daily-activity participant today))
  )
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (< (+ (get rewards-earned daily-data) final-reward) (get max-daily reward-info)) ERR-INVALID-AMOUNT)
    
    ;; Check reward pool availability
    (asserts! (>= (var-get reward-pool) final-reward) ERR-INSUFFICIENT-BALANCE)
    
    ;; Transfer tokens to participant
    (try! (ft-mint? infrastructure-token final-reward participant))
    
    ;; Update reward pool
    (var-set reward-pool (- (var-get reward-pool) final-reward))
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) final-reward))
    
    ;; Update participant stats
    (update-participant-stats participant action-type final-reward)
    
    ;; Update daily activity
    (update-daily-activity participant today final-reward)
    
    ;; Record reward claim
    (record-reward-claim participant action-type final-reward reference-id)
    
    ;; Check for milestone achievements
    (check-milestone-achievement participant)
    
    (ok final-reward)
  )
)

;; Create safety campaign
(define-public (create-safety-campaign 
  (title (string-ascii 100)) 
  (description (string-ascii 500)) 
  (reward-per-participant uint) 
  (max-participants uint) 
  (duration-blocks uint))
  (let (
    (campaign-id stacks-block-height)  ;; Use block height as simple ID
    (total-reward-budget (* reward-per-participant max-participants))
  )
    ;; Check authorization
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (>= (var-get reward-pool) total-reward-budget) ERR-INSUFFICIENT-BALANCE)
    
    ;; Create campaign
    (map-set safety-campaigns
      { campaign-id: campaign-id }
      {
        title: title,
        description: description,
        reward-per-participant: reward-per-participant,
        max-participants: max-participants,
        current-participants: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height duration-blocks),
        status: u1  ;; Active
      }
    )
    
    (ok campaign-id)
  )
)

;; Participate in safety campaign
(define-public (participate-in-campaign (campaign-id uint))
  (let (
    (campaign (unwrap! (map-get? safety-campaigns { campaign-id: campaign-id }) ERR-INVALID-ACTION-TYPE))
    (reward-amount (get reward-per-participant campaign))
  )
    ;; Check campaign is active and has space
    (asserts! (is-eq (get status campaign) u1) ERR-INVALID-ACTION-TYPE)
    (asserts! (< (get current-participants campaign) (get max-participants campaign)) ERR-INVALID-ACTION-TYPE)
    (asserts! (<= stacks-block-height (get end-block campaign)) ERR-INVALID-ACTION-TYPE)
    
    ;; Award participation reward
    (try! (award-participation-tokens tx-sender ACTION-SAFETY-CAMPAIGN campaign-id))
    
    ;; Update campaign participant count
    (map-set safety-campaigns
      { campaign-id: campaign-id }
      (merge campaign { current-participants: (+ (get current-participants campaign) u1) })
    )
    
    (ok reward-amount)
  )
)

;; Claim milestone reward
(define-public (claim-milestone-reward (milestone-level uint))
  (let (
    (participant-data (get-participant-stats tx-sender))
    (milestone-info (unwrap! (map-get? milestone-rewards { milestone-level: milestone-level }) ERR-INVALID-ACTION-TYPE))
    (reward-amount (get reward-amount milestone-info))
  )
    ;; Check milestone eligibility
    (asserts! (>= (get verified-reports participant-data) (get required-reports milestone-info)) ERR-MILESTONE-NOT-REACHED)
    (asserts! (< (get milestone-level participant-data) milestone-level) ERR-REWARD-ALREADY-CLAIMED)
    (asserts! (>= (var-get reward-pool) reward-amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Award milestone tokens
    (try! (ft-mint? infrastructure-token reward-amount tx-sender))
    
    ;; Update reward pool and stats
    (var-set reward-pool (- (var-get reward-pool) reward-amount))
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) reward-amount))
    
    ;; Update participant milestone level
    (update-milestone-level tx-sender milestone-level)
    
    (ok reward-amount)
  )
)

;; Transfer tokens between participants
(define-public (transfer-tokens (amount uint) (recipient principal))
  (begin
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (try! (ft-transfer? infrastructure-token amount tx-sender recipient))
    (ok true)
  )
)

;; Admin function to adjust reward multiplier
(define-public (set-reward-multiplier (new-multiplier uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (var-set reward-multiplier new-multiplier)
    (ok true)
  )
)

;; Read-only functions

;; Get token balance
(define-read-only (get-balance (account principal))
  (ft-get-balance infrastructure-token account)
)

;; Get total supply
(define-read-only (get-total-supply)
  (ft-get-supply infrastructure-token)
)

;; Get participant statistics
(define-read-only (get-participant-stats (participant principal))
  (default-to
    {
      total-reports: u0,
      verified-reports: u0,
      total-rewards: u0,
      reputation-level: u1,
      last-activity: u0,
      milestone-level: u0
    }
    (map-get? participant-stats { participant: participant })
  )
)

;; Get daily activity
(define-read-only (get-daily-activity (participant principal) (date uint))
  (default-to
    { reports-count: u0, rewards-earned: u0 }
    (map-get? daily-activity { participant: participant, date: date })
  )
)

;; Get reward rates
(define-read-only (get-reward-rates (action-type uint))
  (map-get? reward-rates { action-type: action-type })
)

;; Get milestone information
(define-read-only (get-milestone-info (milestone-level uint))
  (map-get? milestone-rewards { milestone-level: milestone-level })
)

;; Get safety campaign
(define-read-only (get-safety-campaign (campaign-id uint))
  (map-get? safety-campaigns { campaign-id: campaign-id })
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    reward-pool: (var-get reward-pool),
    total-rewards-distributed: (var-get total-rewards-distributed),
    current-multiplier: (var-get reward-multiplier),
    total-supply: (ft-get-supply infrastructure-token)
  }
)

;; Private functions

;; Calculate reputation bonus
(define-private (calculate-reputation-bonus (reputation-level uint))
  (if (> reputation-level u5)
    u150  ;; 1.5x multiplier for high reputation
    (if (> reputation-level u3)
      u125  ;; 1.25x multiplier for medium reputation
      (if (> reputation-level u1)
        u110  ;; 1.1x multiplier for some reputation
        u100  ;; 1.0x multiplier for new users
      )
    )
  )
)

;; Update participant statistics
(define-private (update-participant-stats (participant principal) (action-type uint) (reward-amount uint))
  (let (
    (current-stats (get-participant-stats participant))
    (new-total-reports (if (is-eq action-type ACTION-REPORT-POTHOLE) 
      (+ (get total-reports current-stats) u1)
      (get total-reports current-stats)))
    (new-verified-reports (if (is-eq action-type ACTION-VERIFY-REPORT)
      (+ (get verified-reports current-stats) u1)
      (get verified-reports current-stats)))
    (new-reputation-level (calculate-reputation-level new-total-reports new-verified-reports))
  )
    (map-set participant-stats
      { participant: participant }
      {
        total-reports: new-total-reports,
        verified-reports: new-verified-reports,
        total-rewards: (+ (get total-rewards current-stats) reward-amount),
        reputation-level: new-reputation-level,
        last-activity: stacks-block-height,
        milestone-level: (get milestone-level current-stats)
      }
    )
  )
)

;; Calculate reputation level
(define-private (calculate-reputation-level (total-reports uint) (verified-reports uint))
  (let (
    (accuracy-rate (if (> total-reports u0) (/ (* verified-reports u100) total-reports) u0))
  )
    (if (and (> total-reports u50) (> accuracy-rate u90))
      u6  ;; Expert level
      (if (and (> total-reports u25) (> accuracy-rate u80))
        u5  ;; Advanced level
        (if (and (> total-reports u10) (> accuracy-rate u70))
          u4  ;; Intermediate level
          (if (and (> total-reports u5) (> accuracy-rate u60))
            u3  ;; Beginner+ level
            (if (> total-reports u1)
              u2  ;; Beginner level
              u1  ;; New user
            )
          )
        )
      )
    )
  )
)

;; Update daily activity
(define-private (update-daily-activity (participant principal) (date uint) (reward-amount uint))
  (let (
    (current-activity (get-daily-activity participant date))
  )
    (map-set daily-activity
      { participant: participant, date: date }
      {
        reports-count: (+ (get reports-count current-activity) u1),
        rewards-earned: (+ (get rewards-earned current-activity) reward-amount)
      }
    )
  )
)

;; Record reward claim
(define-private (record-reward-claim (participant principal) (action-type uint) (reward-amount uint) (reference-id uint))
  (let (
    (claim-id (+ (var-get total-rewards-distributed) stacks-block-height))  ;; Simple ID generation
  )
    (map-set reward-claims
      { claim-id: claim-id }
      {
        participant: participant,
        action-type: action-type,
        reward-amount: reward-amount,
        claimed-at: stacks-block-height,
        reference-id: reference-id
      }
    )
  )
)

;; Check milestone achievement
(define-private (check-milestone-achievement (participant principal))
  (let (
    (participant-data (get-participant-stats participant))
    (verified-reports (get verified-reports participant-data))
    (current-milestone (get milestone-level participant-data))
  )
    ;; Check for automatic milestone upgrades
    (if (and (>= verified-reports u100) (< current-milestone MILESTONE-PLATINUM))
      (update-milestone-level participant MILESTONE-PLATINUM)
      (if (and (>= verified-reports u50) (< current-milestone MILESTONE-GOLD))
        (update-milestone-level participant MILESTONE-GOLD)
        (if (and (>= verified-reports u25) (< current-milestone MILESTONE-SILVER))
          (update-milestone-level participant MILESTONE-SILVER)
          (if (and (>= verified-reports u10) (< current-milestone MILESTONE-BRONZE))
            (update-milestone-level participant MILESTONE-BRONZE)
            false
          )
        )
      )
    )
  )
)

;; Update milestone level
(define-private (update-milestone-level (participant principal) (new-level uint))
  (let (
    (current-stats (get-participant-stats participant))
  )
    (map-set participant-stats
      { participant: participant }
      (merge current-stats { milestone-level: new-level })
    )
  )
)

