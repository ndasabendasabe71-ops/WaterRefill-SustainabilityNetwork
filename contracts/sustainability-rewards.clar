;; sustainability-rewards
;; Token-based incentive system for station maintenance, plastic reduction, and environmental action

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_INSUFFICIENT_BALANCE (err u402))
(define-constant ERR_INVALID_AMOUNT (err u403))
(define-constant ERR_REWARD_NOT_FOUND (err u404))
(define-constant ERR_ALREADY_CLAIMED (err u405))
(define-constant ERR_TIER_NOT_FOUND (err u406))
(define-constant ERR_INVALID_VERIFICATION (err u407))

;; Token constants
(define-constant TOKEN_NAME "GreenDrops")
(define-constant TOKEN_SYMBOL "GD")
(define-constant TOKEN_DECIMALS u6)
(define-constant INITIAL_SUPPLY u1000000000000) ;; 1M tokens with 6 decimals

;; Reward action types and base points
(define-constant ACTION_STATION_USE u10)          ;; Points per liter refilled
(define-constant ACTION_MAINTENANCE u100)         ;; Points for maintenance tasks
(define-constant ACTION_QUALITY_REPORT u50)       ;; Points for quality reports
(define-constant ACTION_PLASTIC_REDUCTION u25)    ;; Points per plastic item avoided
(define-constant ACTION_REFERRAL u200)            ;; Points for bringing new users
(define-constant ACTION_EDUCATION u75)            ;; Points for educational activities
(define-constant ACTION_COMMUNITY_CLEANUP u150)   ;; Points for cleanup events

;; Reward tier thresholds
(define-constant TIER_BRONZE u1000)
(define-constant TIER_SILVER u5000)
(define-constant TIER_GOLD u15000)
(define-constant TIER_PLATINUM u35000)
(define-constant TIER_DIAMOND u75000)

;; Multiplier bonuses for tiers
(define-constant BRONZE_MULTIPLIER u110)  ;; 1.1x
(define-constant SILVER_MULTIPLIER u125)  ;; 1.25x
(define-constant GOLD_MULTIPLIER u150)    ;; 1.5x
(define-constant PLATINUM_MULTIPLIER u175) ;; 1.75x
(define-constant DIAMOND_MULTIPLIER u200) ;; 2.0x

;; data maps and vars
(define-map token-balances
  { owner: principal }
  { balance: uint }
)

(define-map user-rewards
  { user: principal }
  {
    total-points: uint,
    available-points: uint,
    tokens-earned: uint,
    tokens-redeemed: uint,
    current-tier: uint,
    tier-progress: uint,
    consecutive-days: uint,
    last-activity: uint,
    referrals-made: uint,
    plastic-items-saved: uint
  }
)

(define-map reward-transactions
  { tx-id: uint }
  {
    user: principal,
    action-type: (string-ascii 30),
    points-earned: uint,
    tokens-earned: uint,
    station-id: (optional uint),
    timestamp: uint,
    verified: bool,
    verification-source: (optional principal),
    description: (string-ascii 200),
    bonus-multiplier: uint
  }
)

(define-map partnership-programs
  { partner: principal }
  {
    name: (string-ascii 100),
    reward-multiplier: uint,
    active: bool,
    total-rewards-issued: uint,
    partner-type: (string-ascii 50),
    contact-info: (string-ascii 200),
    special-offers: (list 10 (string-ascii 200))
  }
)

(define-map tier-benefits
  { tier: uint }
  {
    name: (string-ascii 20),
    point-threshold: uint,
    token-multiplier: uint,
    special-benefits: (list 5 (string-ascii 100)),
    monthly-bonus: uint,
    priority-support: bool,
    exclusive-events: bool
  }
)

(define-map monthly-challenges
  { challenge-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 300),
    target-value: uint,
    reward-points: uint,
    start-date: uint,
    end-date: uint,
    active: bool,
    participants: uint,
    completions: uint
  }
)

(define-map user-challenges
  { user: principal, challenge-id: uint }
  {
    progress: uint,
    completed: bool,
    completion-date: (optional uint),
    bonus-earned: uint
  }
)

(define-data-var next-tx-id uint u1)
(define-data-var next-challenge-id uint u1)
(define-data-var total-supply uint INITIAL_SUPPLY)
(define-data-var total-tokens-distributed uint u0)
(define-data-var total-active-users uint u0)
(define-data-var total-plastic-items-saved uint u0)

;; private functions
(define-private (get-user-tier (total-points uint))
  (if (>= total-points TIER_DIAMOND)
      u5
      (if (>= total-points TIER_PLATINUM)
          u4
          (if (>= total-points TIER_GOLD)
              u3
              (if (>= total-points TIER_SILVER)
                  u2
                  (if (>= total-points TIER_BRONZE)
                      u1
                      u0
                  )
              )
          )
      )
  )
)

(define-private (get-tier-multiplier (tier uint))
  (if (is-eq tier u5)
      DIAMOND_MULTIPLIER
      (if (is-eq tier u4)
          PLATINUM_MULTIPLIER
          (if (is-eq tier u3)
              GOLD_MULTIPLIER
              (if (is-eq tier u2)
                  SILVER_MULTIPLIER
                  (if (is-eq tier u1)
                      BRONZE_MULTIPLIER
                      u100
                  )
              )
          )
      )
  )
)

(define-private (calculate-tokens-from-points (points uint) (tier uint))
  (let
    (
      (multiplier (get-tier-multiplier tier))
      (base-tokens (/ points u10))  ;; 10 points = 1 token base rate
    )
    (/ (* base-tokens multiplier) u100)
  )
)

(define-private (update-user-stats (user principal) (points uint) (tokens uint))
  (let
    (
      (current-stats (default-to 
                     { total-points: u0, available-points: u0, tokens-earned: u0, tokens-redeemed: u0,
                       current-tier: u0, tier-progress: u0, consecutive-days: u0, last-activity: u0,
                       referrals-made: u0, plastic-items-saved: u0 }
                     (map-get? user-rewards { user: user })))
      (new-total-points (+ (get total-points current-stats) points))
      (new-available-points (+ (get available-points current-stats) points))
      (new-tier (get-user-tier new-total-points))
      (consecutive-bonus (if (< (- (block-height) (get last-activity current-stats)) u144) ;; Within 24h
                            (+ (get consecutive-days current-stats) u1)
                            u1))
    )
    (map-set user-rewards { user: user }
      {
        total-points: new-total-points,
        available-points: new-available-points,
        tokens-earned: (+ (get tokens-earned current-stats) tokens),
        tokens-redeemed: (get tokens-redeemed current-stats),
        current-tier: new-tier,
        tier-progress: (mod new-total-points (if (is-eq new-tier u5) TIER_DIAMOND 
                                               (if (is-eq new-tier u4) TIER_PLATINUM
                                                 (if (is-eq new-tier u3) TIER_GOLD
                                                   (if (is-eq new-tier u2) TIER_SILVER
                                                     TIER_BRONZE))))),
        consecutive-days: consecutive-bonus,
        last-activity: (block-height),
        referrals-made: (get referrals-made current-stats),
        plastic-items-saved: (get plastic-items-saved current-stats)
      }
    )
    
    ;; Update token balance
    (let
      (
        (current-balance (default-to { balance: u0 } (map-get? token-balances { owner: user })))
      )
      (map-set token-balances { owner: user }
               { balance: (+ (get balance current-balance) tokens) })
    )
  )
)

(define-private (is-authorized-verifier (verifier principal))
  ;; In a production system, this would check against a list of authorized verifiers
  ;; For now, allow contract owner and any registered partner
  (or (is-eq verifier CONTRACT_OWNER)
      (is-some (map-get? partnership-programs { partner: verifier })))
)

;; public functions
(define-public (award-points
                (user principal)
                (action-type (string-ascii 30))
                (base-points uint)
                (station-id (optional uint))
                (description (string-ascii 200)))
  (let
    (
      (tx-id (var-get next-tx-id))
      (current-block (block-height))
      (user-stats (default-to 
                  { total-points: u0, available-points: u0, tokens-earned: u0, tokens-redeemed: u0,
                    current-tier: u0, tier-progress: u0, consecutive-days: u0, last-activity: u0,
                    referrals-made: u0, plastic-items-saved: u0 }
                  (map-get? user-rewards { user: user })))
      (tier-multiplier (get-tier-multiplier (get current-tier user-stats)))
      (consecutive-bonus (if (> (get consecutive-days user-stats) u7) u125 u100)) ;; 25% bonus for 7+ days
      (final-multiplier (/ (* tier-multiplier consecutive-bonus) u100))
      (final-points (/ (* base-points final-multiplier) u100))
      (tokens-earned (calculate-tokens-from-points final-points (get current-tier user-stats)))
    )
    (asserts! (> base-points u0) ERR_INVALID_AMOUNT)
    
    ;; Record the transaction
    (map-set reward-transactions { tx-id: tx-id }
      {
        user: user,
        action-type: action-type,
        points-earned: final-points,
        tokens-earned: tokens-earned,
        station-id: station-id,
        timestamp: current-block,
        verified: (is-authorized-verifier tx-sender),
        verification-source: (some tx-sender),
        description: description,
        bonus-multiplier: final-multiplier
      }
    )
    
    ;; Update user stats and balances
    (update-user-stats user final-points tokens-earned)
    
    ;; Update global counters
    (var-set next-tx-id (+ tx-id u1))
    (var-set total-tokens-distributed (+ (var-get total-tokens-distributed) tokens-earned))
    
    (ok tx-id)
  )
)

(define-public (redeem-tokens (amount uint) (recipient principal))
  (let
    (
      (user-balance (default-to { balance: u0 } (map-get? token-balances { owner: tx-sender })))
      (user-stats (unwrap! (map-get? user-rewards { user: tx-sender }) ERR_REWARD_NOT_FOUND))
    )
    (asserts! (>= (get balance user-balance) amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Update user token balance
    (map-set token-balances { owner: tx-sender }
             { balance: (- (get balance user-balance) amount) })
    
    ;; Update redemption stats
    (map-set user-rewards { user: tx-sender }
             (merge user-stats { tokens-redeemed: (+ (get tokens-redeemed user-stats) amount) }))
    
    ;; Transfer to recipient (in a real implementation, this would be actual token transfer)
    (let
      (
        (recipient-balance (default-to { balance: u0 } (map-get? token-balances { owner: recipient })))
      )
      (map-set token-balances { owner: recipient }
               { balance: (+ (get balance recipient-balance) amount) })
    )
    
    (ok true)
  )
)

(define-public (register-plastic-reduction (items-saved uint) (proof (string-ascii 200)))
  (let
    (
      (points-earned (* items-saved ACTION_PLASTIC_REDUCTION))
      (user-stats (default-to 
                  { total-points: u0, available-points: u0, tokens-earned: u0, tokens-redeemed: u0,
                    current-tier: u0, tier-progress: u0, consecutive-days: u0, last-activity: u0,
                    referrals-made: u0, plastic-items-saved: u0 }
                  (map-get? user-rewards { user: tx-sender })))
    )
    (asserts! (> items-saved u0) ERR_INVALID_AMOUNT)
    
    ;; Update plastic reduction stats
    (map-set user-rewards { user: tx-sender }
             (merge user-stats { plastic-items-saved: (+ (get plastic-items-saved user-stats) items-saved) }))
    
    ;; Update global counter
    (var-set total-plastic-items-saved (+ (var-get total-plastic-items-saved) items-saved))
    
    ;; Award points
    (award-points tx-sender "plastic-reduction" points-earned none proof)
  )
)

(define-public (register-partner
                (partner principal)
                (name (string-ascii 100))
                (partner-type (string-ascii 50))
                (reward-multiplier uint)
                (contact-info (string-ascii 200))
                (offers (list 10 (string-ascii 200))))
  (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
  (asserts! (and (>= reward-multiplier u100) (<= reward-multiplier u300)) ERR_INVALID_AMOUNT)
  
  (map-set partnership-programs { partner: partner }
    {
      name: name,
      reward-multiplier: reward-multiplier,
      active: true,
      total-rewards-issued: u0,
      partner-type: partner-type,
      contact-info: contact-info,
      special-offers: offers
    }
  )
  
  (ok true)
)

(define-public (create-monthly-challenge
                (title (string-ascii 100))
                (description (string-ascii 300))
                (target-value uint)
                (reward-points uint)
                (duration-days uint))
  (let
    (
      (challenge-id (var-get next-challenge-id))
      (current-block (block-height))
      (end-date (+ current-block (* duration-days u144))) ;; Assuming ~144 blocks per day
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (and (> target-value u0) (> reward-points u0)) ERR_INVALID_AMOUNT)
    
    (map-set monthly-challenges { challenge-id: challenge-id }
      {
        title: title,
        description: description,
        target-value: target-value,
        reward-points: reward-points,
        start-date: current-block,
        end-date: end-date,
        active: true,
        participants: u0,
        completions: u0
      }
    )
    
    (var-set next-challenge-id (+ challenge-id u1))
    
    (ok challenge-id)
  )
)

(define-public (join-challenge (challenge-id uint))
  (let
    (
      (challenge (unwrap! (map-get? monthly-challenges { challenge-id: challenge-id }) ERR_REWARD_NOT_FOUND))
    )
    (asserts! (get active challenge) ERR_INVALID_VERIFICATION)
    (asserts! (< (block-height) (get end-date challenge)) ERR_INVALID_VERIFICATION)
    (asserts! (is-none (map-get? user-challenges { user: tx-sender, challenge-id: challenge-id })) ERR_ALREADY_CLAIMED)
    
    (map-set user-challenges { user: tx-sender, challenge-id: challenge-id }
      {
        progress: u0,
        completed: false,
        completion-date: none,
        bonus-earned: u0
      }
    )
    
    ;; Update challenge participant count
    (map-set monthly-challenges { challenge-id: challenge-id }
             (merge challenge { participants: (+ (get participants challenge) u1) }))
    
    (ok true)
  )
)

;; read-only functions
(define-read-only (get-user-rewards (user principal))
  (map-get? user-rewards { user: user })
)

(define-read-only (get-token-balance (owner principal))
  (default-to { balance: u0 } (map-get? token-balances { owner: owner }))
)

(define-read-only (get-reward-transaction (tx-id uint))
  (map-get? reward-transactions { tx-id: tx-id })
)

(define-read-only (get-partner-info (partner principal))
  (map-get? partnership-programs { partner: partner })
)

(define-read-only (get-tier-info (tier uint))
  (map-get? tier-benefits { tier: tier })
)

(define-read-only (get-monthly-challenge (challenge-id uint))
  (map-get? monthly-challenges { challenge-id: challenge-id })
)

(define-read-only (get-user-challenge-progress (user principal) (challenge-id uint))
  (map-get? user-challenges { user: user, challenge-id: challenge-id })
)

(define-read-only (get-system-stats)
  {
    total-supply: (var-get total-supply),
    total-distributed: (var-get total-tokens-distributed),
    active-users: (var-get total-active-users),
    plastic-items-saved: (var-get total-plastic-items-saved),
    distribution-rate: (if (> (var-get total-supply) u0)
                         (/ (* (var-get total-tokens-distributed) u100) (var-get total-supply))
                         u0)
  }
)

(define-read-only (calculate-user-tier-progress (user principal))
  (match (map-get? user-rewards { user: user })
    stats (let
           (
             (current-tier (get current-tier stats))
             (total-points (get total-points stats))
             (next-threshold (if (is-eq current-tier u4) TIER_DIAMOND
                               (if (is-eq current-tier u3) TIER_PLATINUM
                                 (if (is-eq current-tier u2) TIER_GOLD
                                   (if (is-eq current-tier u1) TIER_SILVER
                                     TIER_BRONZE)))))
           )
           {
             current-tier: current-tier,
             current-points: total-points,
             next-threshold: next-threshold,
             progress-percentage: (if (> next-threshold u0)
                                    (/ (* (mod total-points next-threshold) u100) next-threshold)
                                    u100)
           }
         )
    { current-tier: u0, current-points: u0, next-threshold: TIER_BRONZE, progress-percentage: u0 }
  )
)
