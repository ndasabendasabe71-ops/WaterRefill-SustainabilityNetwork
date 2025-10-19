;; refill-station-registry
;; Comprehensive water refill station registration and management system

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_STATION_NOT_FOUND (err u404))
(define-constant ERR_STATION_EXISTS (err u409))
(define-constant ERR_INVALID_LOCATION (err u400))
(define-constant ERR_INVALID_STATUS (err u402))
(define-constant ERR_INVALID_FLOW_RATE (err u403))

;; Station status constants
(define-constant STATUS_ACTIVE "active")
(define-constant STATUS_MAINTENANCE "maintenance")
(define-constant STATUS_INACTIVE "inactive")
(define-constant STATUS_OUT_OF_ORDER "out-of-order")

;; Filter status levels (1-5: poor to excellent)
(define-constant MIN_FILTER_STATUS u1)
(define-constant MAX_FILTER_STATUS u5)

;; Flow rate limits (liters per minute)
(define-constant MIN_FLOW_RATE u1)
(define-constant MAX_FLOW_RATE u20)

;; data maps and vars
(define-map stations
  { station-id: uint }
  {
    location: { lat: int, lon: int },
    status: (string-ascii 20),
    filter-status: uint,
    flow-rate: uint,
    accessibility-compliant: bool,
    last-maintenance: uint,
    operator: principal,
    created-at: uint,
    total-usage: uint,
    rating: uint,
    maintenance-requests: uint
  }
)

(define-map station-metadata
  { station-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    address: (string-ascii 200),
    contact-info: (string-ascii 100),
    operating-hours: (string-ascii 50),
    features: (list 10 (string-ascii 50))
  }
)

(define-map operators-stations
  { operator: principal }
  { station-count: uint, stations: (list 50 uint) }
)

(define-map location-index
  { region: (string-ascii 50) }
  { stations: (list 100 uint) }
)

(define-data-var next-station-id uint u1)
(define-data-var total-stations uint u0)
(define-data-var total-active-stations uint u0)

;; private functions
(define-private (is-valid-location (lat int) (lon int))
  (and
    (>= lat (* -90 1000000))  ;; -90 degrees in micro-degrees
    (<= lat (* 90 1000000))   ;; 90 degrees in micro-degrees
    (>= lon (* -180 1000000)) ;; -180 degrees in micro-degrees
    (<= lon (* 180 1000000))  ;; 180 degrees in micro-degrees
  )
)

(define-private (is-valid-status (status (string-ascii 20)))
  (or
    (is-eq status STATUS_ACTIVE)
    (is-eq status STATUS_MAINTENANCE)
    (is-eq status STATUS_INACTIVE)
    (is-eq status STATUS_OUT_OF_ORDER)
  )
)

(define-private (is-authorized (station-id uint) (caller principal))
  (match (map-get? stations { station-id: station-id })
    station (or (is-eq caller (get operator station)) (is-eq caller CONTRACT_OWNER))
    false
  )
)

(define-private (calculate-distance (lat1 int) (lon1 int) (lat2 int) (lon2 int))
  ;; Simplified distance calculation using Manhattan distance
  ;; Returns distance in micro-degrees
  (+ (if (> lat1 lat2) (- lat1 lat2) (- lat2 lat1))
     (if (> lon1 lon2) (- lon1 lon2) (- lon2 lon1)))
)

(define-private (update-station-count (operator principal) (increment bool))
  (let
    (
      (current-data (default-to { station-count: u0, stations: (list) } 
                                (map-get? operators-stations { operator: operator })))
      (new-count (if increment 
                    (+ (get station-count current-data) u1)
                    (- (get station-count current-data) u1)))
    )
    (map-set operators-stations { operator: operator }
             { station-count: new-count, stations: (get stations current-data) })
  )
)

;; public functions
(define-public (register-station 
                (lat int) 
                (lon int)
                (name (string-ascii 100))
                (description (string-ascii 500))
                (address (string-ascii 200))
                (contact-info (string-ascii 100))
                (operating-hours (string-ascii 50))
                (accessibility-compliant bool))
  (let
    (
      (station-id (var-get next-station-id))
      (current-block (block-height))
    )
    (asserts! (is-valid-location lat lon) ERR_INVALID_LOCATION)
    (asserts! (is-none (map-get? stations { station-id: station-id })) ERR_STATION_EXISTS)
    
    ;; Create station entry
    (map-set stations { station-id: station-id }
      {
        location: { lat: lat, lon: lon },
        status: STATUS_ACTIVE,
        filter-status: u5,  ;; New stations start with excellent filter status
        flow-rate: u10,     ;; Default flow rate
        accessibility-compliant: accessibility-compliant,
        last-maintenance: current-block,
        operator: tx-sender,
        created-at: current-block,
        total-usage: u0,
        rating: u5,         ;; Default rating
        maintenance-requests: u0
      }
    )
    
    ;; Set station metadata
    (map-set station-metadata { station-id: station-id }
      {
        name: name,
        description: description,
        address: address,
        contact-info: contact-info,
        operating-hours: operating-hours,
        features: (list)
      }
    )
    
    ;; Update counters and operator mapping
    (var-set next-station-id (+ station-id u1))
    (var-set total-stations (+ (var-get total-stations) u1))
    (var-set total-active-stations (+ (var-get total-active-stations) u1))
    (update-station-count tx-sender true)
    
    (ok station-id)
  )
)

(define-public (update-station-status (station-id uint) (new-status (string-ascii 20)))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) ERR_STATION_NOT_FOUND))
      (old-status (get status station))
    )
    (asserts! (is-authorized station-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-valid-status new-status) ERR_INVALID_STATUS)
    
    ;; Update station status
    (map-set stations { station-id: station-id }
             (merge station { status: new-status }))
    
    ;; Update active station counter
    (if (and (not (is-eq old-status STATUS_ACTIVE)) (is-eq new-status STATUS_ACTIVE))
        (var-set total-active-stations (+ (var-get total-active-stations) u1))
        (if (and (is-eq old-status STATUS_ACTIVE) (not (is-eq new-status STATUS_ACTIVE)))
            (var-set total-active-stations (- (var-get total-active-stations) u1))
            false
        )
    )
    
    (ok true)
  )
)

(define-public (update-filter-status (station-id uint) (filter-status uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) ERR_STATION_NOT_FOUND))
    )
    (asserts! (is-authorized station-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (and (>= filter-status MIN_FILTER_STATUS) 
                   (<= filter-status MAX_FILTER_STATUS)) ERR_INVALID_STATUS)
    
    (map-set stations { station-id: station-id }
             (merge station { filter-status: filter-status }))
    
    (ok true)
  )
)

(define-public (update-flow-rate (station-id uint) (flow-rate uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) ERR_STATION_NOT_FOUND))
    )
    (asserts! (is-authorized station-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (and (>= flow-rate MIN_FLOW_RATE) 
                   (<= flow-rate MAX_FLOW_RATE)) ERR_INVALID_FLOW_RATE)
    
    (map-set stations { station-id: station-id }
             (merge station { flow-rate: flow-rate }))
    
    (ok true)
  )
)

(define-public (record-maintenance (station-id uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) ERR_STATION_NOT_FOUND))
      (current-block (block-height))
    )
    (asserts! (is-authorized station-id tx-sender) ERR_UNAUTHORIZED)
    
    (map-set stations { station-id: station-id }
             (merge station { 
               last-maintenance: current-block,
               filter-status: u5  ;; Reset to excellent after maintenance
             }))
    
    (ok true)
  )
)

(define-public (record-usage (station-id uint) (usage-amount uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) ERR_STATION_NOT_FOUND))
    )
    (asserts! (is-authorized station-id tx-sender) ERR_UNAUTHORIZED)
    
    (map-set stations { station-id: station-id }
             (merge station { 
               total-usage: (+ (get total-usage station) usage-amount)
             }))
    
    (ok true)
  )
)

;; read-only functions
(define-read-only (get-station (station-id uint))
  (map-get? stations { station-id: station-id })
)

(define-read-only (get-station-metadata (station-id uint))
  (map-get? station-metadata { station-id: station-id })
)

(define-read-only (get-stations-by-operator (operator principal))
  (map-get? operators-stations { operator: operator })
)

(define-read-only (get-stations-near-location (lat int) (lon int) (max-distance uint))
  ;; This would typically be implemented with spatial indexing in a production system
  ;; For now, returns a simplified response
  (ok (list (var-get next-station-id)))
)

(define-read-only (get-total-stations)
  (var-get total-stations)
)

(define-read-only (get-total-active-stations)
  (var-get total-active-stations)
)

(define-read-only (get-station-stats (station-id uint))
  (match (map-get? stations { station-id: station-id })
    station (ok {
      total-usage: (get total-usage station),
      rating: (get rating station),
      maintenance-requests: (get maintenance-requests station),
      uptime: (- (block-height) (get last-maintenance station))
    })
    ERR_STATION_NOT_FOUND
  )
)
