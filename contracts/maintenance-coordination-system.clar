;; maintenance-coordination-system
;; Issue reporting, repair management, and station maintenance coordination system

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_REQUEST_NOT_FOUND (err u404))
(define-constant ERR_INVALID_STATION (err u400))
(define-constant ERR_INVALID_PRIORITY (err u402))
(define-constant ERR_INVALID_STATUS (err u403))
(define-constant ERR_ALREADY_ASSIGNED (err u409))
(define-constant ERR_NOT_CERTIFIED_TECHNICIAN (err u405))

;; Priority levels
(define-constant PRIORITY_LOW u1)
(define-constant PRIORITY_MEDIUM u2)
(define-constant PRIORITY_HIGH u3)
(define-constant PRIORITY_URGENT u4)
(define-constant PRIORITY_EMERGENCY u5)

;; Request status constants
(define-constant STATUS_OPEN "open")
(define-constant STATUS_ASSIGNED "assigned")
(define-constant STATUS_IN_PROGRESS "in-progress")
(define-constant STATUS_COMPLETED "completed")
(define-constant STATUS_CANCELLED "cancelled")
(define-constant STATUS_ON_HOLD "on-hold")

;; Issue types
(define-constant ISSUE_MECHANICAL "mechanical")
(define-constant ISSUE_ELECTRICAL "electrical")
(define-constant ISSUE_FILTER "filter")
(define-constant ISSUE_VANDALISM "vandalism")
(define-constant ISSUE_QUALITY "quality")
(define-constant ISSUE_OTHER "other")

;; data maps and vars
(define-map maintenance-requests
  { request-id: uint }
  {
    station-id: uint,
    issue-type: (string-ascii 50),
    priority: uint,
    description: (string-ascii 500),
    reported-by: principal,
    assigned-to: (optional principal),
    status: (string-ascii 20),
    created-at: uint,
    assigned-at: (optional uint),
    started-at: (optional uint),
    completed-at: (optional uint),
    estimated-cost: uint,
    actual-cost: (optional uint),
    parts-required: (list 10 (string-ascii 100)),
    work-notes: (string-ascii 1000),
    photo-evidence: (string-ascii 200),
    satisfaction-rating: (optional uint)
  }
)

(define-map certified-technicians
  { technician: principal }
  {
    certification-level: uint,
    specializations: (list 10 (string-ascii 50)),
    active-requests: uint,
    max-requests: uint,
    completed-jobs: uint,
    average-rating: uint,
    hourly-rate: uint,
    available: bool,
    contact-info: (string-ascii 200),
    service-area: (list 20 (string-ascii 50))
  }
)

(define-map station-maintenance-history
  { station-id: uint }
  {
    total-requests: uint,
    completed-requests: uint,
    average-resolution-time: uint,
    total-cost: uint,
    last-maintenance: uint,
    preventive-maintenance-due: uint,
    reliability-score: uint,
    downtime-hours: uint
  }
)

(define-map vandalism-reports
  { report-id: uint }
  {
    station-id: uint,
    damage-type: (string-ascii 100),
    severity: uint,
    reported-at: uint,
    reported-by: principal,
    police-report-filed: bool,
    insurance-claim: (optional uint),
    repair-cost: uint,
    prevention-measures: (string-ascii 300)
  }
)

(define-map work-orders
  { order-id: uint }
  {
    request-id: uint,
    technician: principal,
    scheduled-date: uint,
    estimated-duration: uint,
    parts-ordered: (list 10 (string-ascii 100)),
    special-instructions: (string-ascii 500),
    safety-requirements: (string-ascii 300),
    status: (string-ascii 20)
  }
)

(define-data-var next-request-id uint u1)
(define-data-var next-report-id uint u1)
(define-data-var next-order-id uint u1)
(define-data-var total-requests uint u0)
(define-data-var total-completed-requests uint u0)
(define-data-var total-active-technicians uint u0)

;; private functions
(define-private (is-valid-priority (priority uint))
  (and (>= priority PRIORITY_LOW) (<= priority PRIORITY_EMERGENCY))
)

(define-private (is-valid-status (status (string-ascii 20)))
  (or
    (is-eq status STATUS_OPEN)
    (is-eq status STATUS_ASSIGNED)
    (is-eq status STATUS_IN_PROGRESS)
    (is-eq status STATUS_COMPLETED)
    (is-eq status STATUS_CANCELLED)
    (is-eq status STATUS_ON_HOLD)
  )
)

(define-private (is-certified-technician (technician principal))
  (match (map-get? certified-technicians { technician: technician })
    tech (and (get available tech) 
              (>= (get certification-level tech) u1)
              (< (get active-requests tech) (get max-requests tech)))
    false
  )
)

(define-private (calculate-priority-multiplier (priority uint))
  (if (is-eq priority PRIORITY_EMERGENCY)
      u5
      (if (is-eq priority PRIORITY_URGENT)
          u3
          (if (is-eq priority PRIORITY_HIGH)
              u2
              u1
          )
      )
  )
)

(define-private (update-station-history (station-id uint) (cost uint) (resolution-time uint))
  (let
    (
      (current-history (default-to 
                       { total-requests: u0, completed-requests: u0, average-resolution-time: u0,
                         total-cost: u0, last-maintenance: u0, preventive-maintenance-due: u0,
                         reliability-score: u100, downtime-hours: u0 }
                       (map-get? station-maintenance-history { station-id: station-id })))
      (new-total (+ (get total-requests current-history) u1))
      (new-completed (+ (get completed-requests current-history) u1))
      (new-total-cost (+ (get total-cost current-history) cost))
      (new-avg-time (/ (+ (* (get average-resolution-time current-history) 
                             (get completed-requests current-history))
                          resolution-time)
                       new-completed))
    )
    (map-set station-maintenance-history { station-id: station-id }
      {
        total-requests: new-total,
        completed-requests: new-completed,
        average-resolution-time: new-avg-time,
        total-cost: new-total-cost,
        last-maintenance: (block-height),
        preventive-maintenance-due: (+ (block-height) u4032), ;; ~28 days
        reliability-score: (/ (* new-completed u100) new-total),
        downtime-hours: (get downtime-hours current-history)
      }
    )
  )
)

(define-private (update-technician-stats (technician principal) (increment bool) (rating (optional uint)))
  (let
    (
      (tech (unwrap! (map-get? certified-technicians { technician: technician }) false))
      (new-active (if increment 
                     (+ (get active-requests tech) u1)
                     (- (get active-requests tech) u1)))
      (new-completed (if increment 
                        (get completed-jobs tech)
                        (+ (get completed-jobs tech) u1)))
      (new-rating (match rating
                   provided-rating (/ (+ (* (get average-rating tech) (get completed-jobs tech))
                                         provided-rating)
                                     (+ (get completed-jobs tech) u1))
                   (get average-rating tech)))
    )
    (map-set certified-technicians { technician: technician }
             (merge tech {
               active-requests: new-active,
               completed-jobs: new-completed,
               average-rating: new-rating
             }))
  )
)

;; public functions
(define-public (report-maintenance-issue
                (station-id uint)
                (issue-type (string-ascii 50))
                (priority uint)
                (description (string-ascii 500))
                (photo-evidence (string-ascii 200)))
  (let
    (
      (request-id (var-get next-request-id))
      (current-block (block-height))
    )
    (asserts! (> station-id u0) ERR_INVALID_STATION)
    (asserts! (is-valid-priority priority) ERR_INVALID_PRIORITY)
    
    (map-set maintenance-requests { request-id: request-id }
      {
        station-id: station-id,
        issue-type: issue-type,
        priority: priority,
        description: description,
        reported-by: tx-sender,
        assigned-to: none,
        status: STATUS_OPEN,
        created-at: current-block,
        assigned-at: none,
        started-at: none,
        completed-at: none,
        estimated-cost: u0,
        actual-cost: none,
        parts-required: (list),
        work-notes: "",
        photo-evidence: photo-evidence,
        satisfaction-rating: none
      }
    )
    
    (var-set next-request-id (+ request-id u1))
    (var-set total-requests (+ (var-get total-requests) u1))
    
    (ok request-id)
  )
)

(define-public (assign-maintenance-request (request-id uint) (technician principal))
  (let
    (
      (request (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
      (current-block (block-height))
    )
    (asserts! (is-eq (get status request) STATUS_OPEN) ERR_INVALID_STATUS)
    (asserts! (is-certified-technician technician) ERR_NOT_CERTIFIED_TECHNICIAN)
    (asserts! (is-none (get assigned-to request)) ERR_ALREADY_ASSIGNED)
    
    ;; Update request
    (map-set maintenance-requests { request-id: request-id }
             (merge request {
               assigned-to: (some technician),
               status: STATUS_ASSIGNED,
               assigned-at: (some current-block)
             }))
    
    ;; Update technician stats
    (update-technician-stats technician true none)
    
    (ok true)
  )
)

(define-public (start-maintenance-work (request-id uint))
  (let
    (
      (request (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
      (current-block (block-height))
    )
    (asserts! (is-eq (some tx-sender) (get assigned-to request)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request) STATUS_ASSIGNED) ERR_INVALID_STATUS)
    
    (map-set maintenance-requests { request-id: request-id }
             (merge request {
               status: STATUS_IN_PROGRESS,
               started-at: (some current-block)
             }))
    
    (ok true)
  )
)

(define-public (complete-maintenance-request
                (request-id uint)
                (actual-cost uint)
                (work-notes (string-ascii 1000))
                (parts-used (list 10 (string-ascii 100))))
  (let
    (
      (request (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
      (current-block (block-height))
      (resolution-time (- current-block (get created-at request)))
    )
    (asserts! (is-eq (some tx-sender) (get assigned-to request)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request) STATUS_IN_PROGRESS) ERR_INVALID_STATUS)
    
    ;; Update request
    (map-set maintenance-requests { request-id: request-id }
             (merge request {
               status: STATUS_COMPLETED,
               completed-at: (some current-block),
               actual-cost: (some actual-cost),
               work-notes: work-notes,
               parts-required: parts-used
             }))
    
    ;; Update station history
    (update-station-history (get station-id request) actual-cost resolution-time)
    
    ;; Update technician stats
    (update-technician-stats (unwrap-panic (get assigned-to request)) false none)
    
    ;; Update counters
    (var-set total-completed-requests (+ (var-get total-completed-requests) u1))
    
    (ok true)
  )
)

(define-public (rate-maintenance-work (request-id uint) (rating uint))
  (let
    (
      (request (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get reported-by request)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request) STATUS_COMPLETED) ERR_INVALID_STATUS)
    (asserts! (and (>= rating u1) (<= rating u5)) ERR_INVALID_PRIORITY)
    
    (map-set maintenance-requests { request-id: request-id }
             (merge request { satisfaction-rating: (some rating) }))
    
    ;; Update technician rating
    (match (get assigned-to request)
      technician (update-technician-stats technician false (some rating))
      false
    )
    
    (ok true)
  )
)

(define-public (report-vandalism
                (station-id uint)
                (damage-type (string-ascii 100))
                (severity uint)
                (police-report-filed bool)
                (estimated-cost uint))
  (let
    (
      (report-id (var-get next-report-id))
      (current-block (block-height))
    )
    (asserts! (> station-id u0) ERR_INVALID_STATION)
    (asserts! (and (>= severity u1) (<= severity u5)) ERR_INVALID_PRIORITY)
    
    (map-set vandalism-reports { report-id: report-id }
      {
        station-id: station-id,
        damage-type: damage-type,
        severity: severity,
        reported-at: current-block,
        reported-by: tx-sender,
        police-report-filed: police-report-filed,
        insurance-claim: none,
        repair-cost: estimated-cost,
        prevention-measures: ""
      }
    )
    
    (var-set next-report-id (+ report-id u1))
    
    (ok report-id)
  )
)

(define-public (certify-technician
                (technician principal)
                (certification-level uint)
                (specializations (list 10 (string-ascii 50)))
                (hourly-rate uint)
                (max-requests uint)
                (service-area (list 20 (string-ascii 50)))
                (contact-info (string-ascii 200)))
  (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
  (asserts! (and (>= certification-level u1) (<= certification-level u5)) ERR_INVALID_PRIORITY)
  
  (map-set certified-technicians { technician: technician }
    {
      certification-level: certification-level,
      specializations: specializations,
      active-requests: u0,
      max-requests: max-requests,
      completed-jobs: u0,
      average-rating: u5,
      hourly-rate: hourly-rate,
      available: true,
      contact-info: contact-info,
      service-area: service-area
    }
  )
  
  (var-set total-active-technicians (+ (var-get total-active-technicians) u1))
  
  (ok true)
)

;; read-only functions
(define-read-only (get-maintenance-request (request-id uint))
  (map-get? maintenance-requests { request-id: request-id })
)

(define-read-only (get-technician-info (technician principal))
  (map-get? certified-technicians { technician: technician })
)

(define-read-only (get-station-maintenance-history (station-id uint))
  (map-get? station-maintenance-history { station-id: station-id })
)

(define-read-only (get-vandalism-report (report-id uint))
  (map-get? vandalism-reports { report-id: report-id })
)

(define-read-only (get-system-stats)
  {
    total-requests: (var-get total-requests),
    total-completed: (var-get total-completed-requests),
    completion-rate: (if (> (var-get total-requests) u0)
                        (/ (* (var-get total-completed-requests) u100) (var-get total-requests))
                        u0),
    active-technicians: (var-get total-active-technicians)
  }
)

(define-read-only (is-maintenance-due (station-id uint))
  (match (map-get? station-maintenance-history { station-id: station-id })
    history (>= (block-height) (get preventive-maintenance-due history))
    true  ;; If no history, assume maintenance is due
  )
)

(define-read-only (get-technician-workload (technician principal))
  (match (map-get? certified-technicians { technician: technician })
    tech {
      active-requests: (get active-requests tech),
      max-capacity: (get max-requests tech),
      utilization: (/ (* (get active-requests tech) u100) (get max-requests tech)),
      available: (get available tech)
    }
    { active-requests: u0, max-capacity: u0, utilization: u0, available: false }
  )
)
