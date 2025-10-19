;; quality-assurance-monitor
;; Water quality testing, filter management, and safety protocol system

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_TEST_NOT_FOUND (err u404))
(define-constant ERR_INVALID_STATION (err u400))
(define-constant ERR_INVALID_TEST_PARAMS (err u402))
(define-constant ERR_TEST_FAILED (err u403))
(define-constant ERR_INSPECTOR_NOT_CERTIFIED (err u405))

;; Test parameter limits (scaled by 100 for precision)
(define-constant MIN_PH_LEVEL u650)     ;; pH 6.5
(define-constant MAX_PH_LEVEL u850)     ;; pH 8.5
(define-constant MAX_BACTERIA_COUNT u0) ;; 0 bacteria per 100ml
(define-constant MAX_CHEMICAL_LEVELS u500) ;; Max chemical concentration
(define-constant MIN_FILTER_LIFE u30)   ;; Minimum 30 days filter life

;; Test status constants
(define-constant STATUS_PASSED "passed")
(define-constant STATUS_FAILED "failed")
(define-constant STATUS_PENDING "pending")
(define-constant STATUS_REVIEW "review")

;; Alert levels
(define-constant ALERT_NONE u0)
(define-constant ALERT_LOW u1)
(define-constant ALERT_MEDIUM u2)
(define-constant ALERT_HIGH u3)
(define-constant ALERT_CRITICAL u4)

;; data maps and vars
(define-map quality-tests
  { test-id: uint }
  {
    station-id: uint,
    ph-level: uint,
    bacteria-count: uint,
    chemical-levels: uint,
    turbidity: uint,
    chlorine-level: uint,
    test-timestamp: uint,
    inspector: principal,
    passed: bool,
    status: (string-ascii 20),
    notes: (string-ascii 500),
    certification-number: (string-ascii 50),
    retest-required: bool
  }
)

(define-map filter-management
  { station-id: uint }
  {
    filter-type: (string-ascii 50),
    installation-date: uint,
    last-replacement: uint,
    expected-lifespan: uint,
    replacement-due: uint,
    performance-score: uint,
    replacement-count: uint,
    maintenance-alerts: uint,
    cost-per-replacement: uint
  }
)

(define-map safety-alerts
  { alert-id: uint }
  {
    station-id: uint,
    alert-level: uint,
    alert-type: (string-ascii 50),
    description: (string-ascii 300),
    created-at: uint,
    resolved-at: (optional uint),
    resolved-by: (optional principal),
    status: (string-ascii 20),
    priority: uint
  }
)

(define-map certified-inspectors
  { inspector: principal }
  {
    certification-level: uint,
    certification-date: uint,
    expiry-date: uint,
    tests-conducted: uint,
    accuracy-rating: uint,
    regions-authorized: (list 20 (string-ascii 50)),
    contact-info: (string-ascii 200)
  }
)

(define-map station-compliance
  { station-id: uint }
  {
    last-test-date: uint,
    compliance-score: uint,
    consecutive-passes: uint,
    total-tests: uint,
    failed-tests: uint,
    next-required-test: uint,
    compliance-status: (string-ascii 20)
  }
)

(define-data-var next-test-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var total-tests uint u0)
(define-data-var total-passed-tests uint u0)
(define-data-var total-active-alerts uint u0)

;; private functions
(define-private (is-inspector-certified (inspector principal))
  (match (map-get? certified-inspectors { inspector: inspector })
    cert (and (> (get expiry-date cert) (block-height))
              (>= (get certification-level cert) u1))
    false
  )
)

(define-private (calculate-test-score (ph uint) (bacteria uint) (chemicals uint) (turbidity uint))
  (let
    (
      (ph-score (if (and (>= ph MIN_PH_LEVEL) (<= ph MAX_PH_LEVEL)) u25 u0))
      (bacteria-score (if (<= bacteria MAX_BACTERIA_COUNT) u25 u0))
      (chemical-score (if (<= chemicals MAX_CHEMICAL_LEVELS) u25 u0))
      (turbidity-score (if (<= turbidity u500) u25 u0))
    )
    (+ ph-score bacteria-score chemical-score turbidity-score)
  )
)

(define-private (determine-alert-level (test-score uint) (bacteria uint) (chemicals uint))
  (if (or (> bacteria u10) (> chemicals u800))
      ALERT_CRITICAL
      (if (or (< test-score u50) (> bacteria u5))
          ALERT_HIGH
          (if (< test-score u75)
              ALERT_MEDIUM
              (if (< test-score u90)
                  ALERT_LOW
                  ALERT_NONE
              )
          )
      )
  )
)

(define-private (update-station-compliance (station-id uint) (test-passed bool))
  (let
    (
      (current-compliance (default-to 
                          { last-test-date: u0, compliance-score: u100, consecutive-passes: u0,
                            total-tests: u0, failed-tests: u0, next-required-test: u0,
                            compliance-status: "good" }
                          (map-get? station-compliance { station-id: station-id })))
      (new-total (+ (get total-tests current-compliance) u1))
      (new-failed (if test-passed (get failed-tests current-compliance)
                                 (+ (get failed-tests current-compliance) u1)))
      (new-consecutive (if test-passed (+ (get consecutive-passes current-compliance) u1) u0))
      (new-score (/ (* (- new-total new-failed) u100) new-total))
    )
    (map-set station-compliance { station-id: station-id }
      {
        last-test-date: (block-height),
        compliance-score: new-score,
        consecutive-passes: new-consecutive,
        total-tests: new-total,
        failed-tests: new-failed,
        next-required-test: (+ (block-height) u2016), ;; ~14 days
        compliance-status: (if (>= new-score u80) "good" "needs-attention")
      }
    )
  )
)

;; public functions
(define-public (conduct-quality-test
                (station-id uint)
                (ph-level uint)
                (bacteria-count uint)
                (chemical-levels uint)
                (turbidity uint)
                (chlorine-level uint)
                (notes (string-ascii 500))
                (certification-number (string-ascii 50)))
  (let
    (
      (test-id (var-get next-test-id))
      (test-score (calculate-test-score ph-level bacteria-count chemical-levels turbidity))
      (test-passed (>= test-score u75))
      (current-block (block-height))
      (alert-level (determine-alert-level test-score bacteria-count chemical-levels))
    )
    (asserts! (is-inspector-certified tx-sender) ERR_INSPECTOR_NOT_CERTIFIED)
    (asserts! (> station-id u0) ERR_INVALID_STATION)
    (asserts! (and (> ph-level u0) (> chemical-levels u0)) ERR_INVALID_TEST_PARAMS)
    
    ;; Record the test
    (map-set quality-tests { test-id: test-id }
      {
        station-id: station-id,
        ph-level: ph-level,
        bacteria-count: bacteria-count,
        chemical-levels: chemical-levels,
        turbidity: turbidity,
        chlorine-level: chlorine-level,
        test-timestamp: current-block,
        inspector: tx-sender,
        passed: test-passed,
        status: (if test-passed STATUS_PASSED STATUS_FAILED),
        notes: notes,
        certification-number: certification-number,
        retest-required: (not test-passed)
      }
    )
    
    ;; Update compliance tracking
    (update-station-compliance station-id test-passed)
    
    ;; Create safety alert if needed
    (if (>= alert-level ALERT_MEDIUM)
        (create-safety-alert station-id alert-level "water-quality" 
                           "Water quality test indicates potential safety concern")
        (ok true)
    )
    
    ;; Update counters
    (var-set next-test-id (+ test-id u1))
    (var-set total-tests (+ (var-get total-tests) u1))
    (if test-passed 
        (var-set total-passed-tests (+ (var-get total-passed-tests) u1))
        false
    )
    
    (ok test-id)
  )
)

(define-public (register-filter-replacement
                (station-id uint)
                (filter-type (string-ascii 50))
                (expected-lifespan uint)
                (cost uint))
  (let
    (
      (current-block (block-height))
      (replacement-due (+ current-block expected-lifespan))
      (current-filter (map-get? filter-management { station-id: station-id }))
    )
    (asserts! (> station-id u0) ERR_INVALID_STATION)
    
    (map-set filter-management { station-id: station-id }
      {
        filter-type: filter-type,
        installation-date: current-block,
        last-replacement: current-block,
        expected-lifespan: expected-lifespan,
        replacement-due: replacement-due,
        performance-score: u100,
        replacement-count: (match current-filter
                           existing (+ (get replacement-count existing) u1)
                           u1),
        maintenance-alerts: u0,
        cost-per-replacement: cost
      }
    )
    
    (ok true)
  )
)

(define-public (create-safety-alert
                (station-id uint)
                (alert-level uint)
                (alert-type (string-ascii 50))
                (description (string-ascii 300)))
  (let
    (
      (alert-id (var-get next-alert-id))
      (current-block (block-height))
    )
    (asserts! (and (>= alert-level ALERT_NONE) (<= alert-level ALERT_CRITICAL)) ERR_INVALID_TEST_PARAMS)
    
    (map-set safety-alerts { alert-id: alert-id }
      {
        station-id: station-id,
        alert-level: alert-level,
        alert-type: alert-type,
        description: description,
        created-at: current-block,
        resolved-at: none,
        resolved-by: none,
        status: "active",
        priority: alert-level
      }
    )
    
    (var-set next-alert-id (+ alert-id u1))
    (var-set total-active-alerts (+ (var-get total-active-alerts) u1))
    
    (ok alert-id)
  )
)

(define-public (resolve-safety-alert (alert-id uint) (resolution-notes (string-ascii 500)))
  (let
    (
      (alert (unwrap! (map-get? safety-alerts { alert-id: alert-id }) ERR_TEST_NOT_FOUND))
      (current-block (block-height))
    )
    (asserts! (is-eq (get status alert) "active") ERR_INVALID_TEST_PARAMS)
    
    (map-set safety-alerts { alert-id: alert-id }
             (merge alert {
               resolved-at: (some current-block),
               resolved-by: (some tx-sender),
               status: "resolved"
             }))
    
    (var-set total-active-alerts (- (var-get total-active-alerts) u1))
    
    (ok true)
  )
)

(define-public (certify-inspector
                (inspector principal)
                (certification-level uint)
                (regions (list 20 (string-ascii 50)))
                (contact-info (string-ascii 200)))
  (let
    (
      (current-block (block-height))
      (expiry-date (+ current-block u52560)) ;; ~1 year
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (and (>= certification-level u1) (<= certification-level u5)) ERR_INVALID_TEST_PARAMS)
    
    (map-set certified-inspectors { inspector: inspector }
      {
        certification-level: certification-level,
        certification-date: current-block,
        expiry-date: expiry-date,
        tests-conducted: u0,
        accuracy-rating: u100,
        regions-authorized: regions,
        contact-info: contact-info
      }
    )
    
    (ok true)
  )
)

;; read-only functions
(define-read-only (get-quality-test (test-id uint))
  (map-get? quality-tests { test-id: test-id })
)

(define-read-only (get-filter-info (station-id uint))
  (map-get? filter-management { station-id: station-id })
)

(define-read-only (get-safety-alert (alert-id uint))
  (map-get? safety-alerts { alert-id: alert-id })
)

(define-read-only (get-inspector-certification (inspector principal))
  (map-get? certified-inspectors { inspector: inspector })
)

(define-read-only (get-station-compliance (station-id uint))
  (map-get? station-compliance { station-id: station-id })
)

(define-read-only (get-system-stats)
  {
    total-tests: (var-get total-tests),
    total-passed-tests: (var-get total-passed-tests),
    pass-rate: (if (> (var-get total-tests) u0) 
                   (/ (* (var-get total-passed-tests) u100) (var-get total-tests))
                   u0),
    total-active-alerts: (var-get total-active-alerts)
  }
)

(define-read-only (is-filter-due-for-replacement (station-id uint))
  (match (map-get? filter-management { station-id: station-id })
    filter-info (>= (block-height) (get replacement-due filter-info))
    true  ;; If no filter info, assume replacement needed
  )
)
