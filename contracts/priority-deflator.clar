;; Priority Deflator Smart Contract
;; Automatically downgrades email priority levels to reduce stress and false urgency
;; Maintains transparent tracking of all priority adjustments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-priority (err u101))
(define-constant err-email-not-found (err u102))
(define-constant err-already-processed (err u103))
(define-constant err-invalid-email-id (err u104))

;; Priority level constants
(define-constant PRIORITY-URGENT u4)
(define-constant PRIORITY-HIGH u3)
(define-constant PRIORITY-MEDIUM u2)
(define-constant PRIORITY-LOW u1)
(define-constant PRIORITY-NEVER u0)

;; Data Variables
(define-data-var total-emails-processed uint u0)
(define-data-var total-deflations uint u0)
(define-data-var contract-enabled bool true)
(define-data-var deflation-rate uint u100) ;; Percentage rate

;; Data Maps
;; Store email metadata with priority information
(define-map emails
  { email-id: uint }
  {
    sender: principal,
    original-priority: uint,
    current-priority: uint,
    deflation-count: uint,
    timestamp: uint,
    processed: bool
  }
)

;; Track priority statistics
(define-map priority-stats
  { priority-level: uint }
  {
    total-count: uint,
    deflated-count: uint
  }
)

;; User deflation history
(define-map user-history
  { user: principal }
  {
    total-emails: uint,
    total-deflations: uint,
    last-activity: uint
  }
)

;; Deflation rules mapping
(define-map deflation-rules
  { from-priority: uint }
  { to-priority: uint }
)

;; Initialize deflation rules
(map-set deflation-rules { from-priority: PRIORITY-URGENT } { to-priority: PRIORITY-HIGH })
(map-set deflation-rules { from-priority: PRIORITY-HIGH } { to-priority: PRIORITY-MEDIUM })
(map-set deflation-rules { from-priority: PRIORITY-MEDIUM } { to-priority: PRIORITY-LOW })
(map-set deflation-rules { from-priority: PRIORITY-LOW } { to-priority: PRIORITY-NEVER })

;; Initialize priority statistics
(map-set priority-stats { priority-level: PRIORITY-URGENT } { total-count: u0, deflated-count: u0 })
(map-set priority-stats { priority-level: PRIORITY-HIGH } { total-count: u0, deflated-count: u0 })
(map-set priority-stats { priority-level: PRIORITY-MEDIUM } { total-count: u0, deflated-count: u0 })
(map-set priority-stats { priority-level: PRIORITY-LOW } { total-count: u0, deflated-count: u0 })

;; Read-only functions

;; Get email details by ID
(define-read-only (get-email-info (email-id uint))
  (ok (map-get? emails { email-id: email-id }))
)

;; Get current priority of an email
(define-read-only (get-current-priority (email-id uint))
  (match (map-get? emails { email-id: email-id })
    email-data (ok (get current-priority email-data))
    err-email-not-found
  )
)

;; Get priority statistics
(define-read-only (get-priority-statistics (priority-level uint))
  (ok (map-get? priority-stats { priority-level: priority-level }))
)

;; Get user history
(define-read-only (get-user-history (user principal))
  (ok (map-get? user-history { user: user }))
)

;; Get total emails processed
(define-read-only (get-total-processed)
  (ok (var-get total-emails-processed))
)

;; Get total deflations
(define-read-only (get-total-deflations)
  (ok (var-get total-deflations))
)

;; Check if contract is enabled
(define-read-only (is-contract-enabled)
  (ok (var-get contract-enabled))
)

;; Get deflation rule for a priority level
(define-read-only (get-deflation-rule (from-priority uint))
  (ok (map-get? deflation-rules { from-priority: from-priority }))
)

;; Calculate deflation effectiveness (percentage)
(define-read-only (get-deflation-rate)
  (let
    (
      (total (var-get total-emails-processed))
      (deflated (var-get total-deflations))
    )
    (if (> total u0)
      (ok (/ (* deflated u100) total))
      (ok u0)
    )
  )
)

;; Public functions

;; Register new email with initial priority
(define-public (register-email (email-id uint) (initial-priority uint))
  (begin
    (asserts! (var-get contract-enabled) err-owner-only)
    (asserts! (<= initial-priority PRIORITY-URGENT) err-invalid-priority)
    (asserts! (is-none (map-get? emails { email-id: email-id })) err-already-processed)
    
    (map-set emails
      { email-id: email-id }
      {
        sender: tx-sender,
        original-priority: initial-priority,
        current-priority: initial-priority,
        deflation-count: u0,
        timestamp: stacks-block-height,
        processed: false
      }
    )
    
    ;; Update statistics
    (update-priority-stats initial-priority false)
    (var-set total-emails-processed (+ (var-get total-emails-processed) u1))
    
    (ok true)
  )
)

;; Downgrade email priority
(define-public (downgrade-priority (email-id uint))
  (let
    (
      (email-data (unwrap! (map-get? emails { email-id: email-id }) err-email-not-found))
      (current-priority (get current-priority email-data))
      (deflation-rule (unwrap! (map-get? deflation-rules { from-priority: current-priority }) err-invalid-priority))
      (new-priority (get to-priority deflation-rule))
    )
    (asserts! (var-get contract-enabled) err-owner-only)
    (asserts! (is-eq (get sender email-data) tx-sender) err-owner-only)
    
    ;; Update email record
    (map-set emails
      { email-id: email-id }
      (merge email-data {
        current-priority: new-priority,
        deflation-count: (+ (get deflation-count email-data) u1),
        processed: true
      })
    )
    
    ;; Update statistics
    (update-priority-stats current-priority true)
    (var-set total-deflations (+ (var-get total-deflations) u1))
    
    ;; Update user history
    (update-user-history tx-sender)
    
    (ok new-priority)
  )
)

;; Batch downgrade multiple emails
(define-public (batch-downgrade (email-ids (list 10 uint)))
  (begin
    (asserts! (var-get contract-enabled) err-owner-only)
    (ok (map downgrade-priority-internal email-ids))
  )
)

;; Private functions

;; Internal downgrade function for batch processing
(define-private (downgrade-priority-internal (email-id uint))
  (match (downgrade-priority email-id)
    success true
    error false
  )
)

;; Update priority statistics
(define-private (update-priority-stats (priority-level uint) (deflated bool))
  (let
    (
      (current-stats (default-to 
        { total-count: u0, deflated-count: u0 }
        (map-get? priority-stats { priority-level: priority-level })
      ))
    )
    (map-set priority-stats
      { priority-level: priority-level }
      {
        total-count: (+ (get total-count current-stats) u1),
        deflated-count: (if deflated 
          (+ (get deflated-count current-stats) u1)
          (get deflated-count current-stats)
        )
      }
    )
  )
)

;; Update user history
(define-private (update-user-history (user principal))
  (let
    (
      (current-history (default-to
        { total-emails: u0, total-deflations: u0, last-activity: u0 }
        (map-get? user-history { user: user })
      ))
    )
    (map-set user-history
      { user: user }
      {
        total-emails: (+ (get total-emails current-history) u1),
        total-deflations: (+ (get total-deflations current-history) u1),
        last-activity: stacks-block-height
      }
    )
  )
)

;; Admin functions

;; Toggle contract enabled status
(define-public (toggle-contract (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-enabled enabled)
    (ok true)
  )
)

;; Update deflation rule
(define-public (update-deflation-rule (from-priority uint) (to-priority uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= from-priority PRIORITY-URGENT) err-invalid-priority)
    (asserts! (<= to-priority PRIORITY-URGENT) err-invalid-priority)
    
    (map-set deflation-rules
      { from-priority: from-priority }
      { to-priority: to-priority }
    )
    (ok true)
  )
)

