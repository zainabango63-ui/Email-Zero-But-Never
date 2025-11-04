;; Newsletter Aggregator Smart Contract
;; Consolidates multiple newsletters into single digestible summaries
;; Creates TL;DR versions you can safely ignore while feeling organized

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-newsletter (err u201))
(define-constant err-not-found (err u202))
(define-constant err-already-exists (err u203))
(define-constant err-max-newsletters (err u204))
(define-constant err-invalid-digest (err u205))
(define-constant err-unauthorized (err u206))

;; Newsletter limits
(define-constant MAX-NEWSLETTERS-PER-DIGEST u200)
(define-constant MAX-TITLE-LENGTH u100)
(define-constant MAX-SUMMARY-LENGTH u500)

;; Data Variables
(define-data-var total-newsletters uint u0)
(define-data-var total-digests uint u0)
(define-data-var contract-active bool true)
(define-data-var next-newsletter-id uint u1)
(define-data-var next-digest-id uint u1)

;; Data Maps

;; Store newsletter metadata
(define-map newsletters
  { newsletter-id: uint }
  {
    owner: principal,
    title: (string-ascii 100),
    source: (string-ascii 100),
    category: (string-ascii 50),
    timestamp: uint,
    aggregated: bool,
    digest-id: (optional uint)
  }
)

;; Store digest information
(define-map digests
  { digest-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    newsletter-count: uint,
    created-at: uint,
    summary: (string-ascii 500),
    read-status: bool
  }
)

;; Track newsletters in each digest
(define-map digest-newsletters
  { digest-id: uint, position: uint }
  { newsletter-id: uint }
)

;; User subscription tracking
(define-map user-subscriptions
  { user: principal }
  {
    total-newsletters: uint,
    total-digests: uint,
    last-aggregation: uint,
    unread-count: uint
  }
)

;; Newsletter statistics by category
(define-map category-stats
  { category: (string-ascii 50) }
  {
    total-count: uint,
    aggregated-count: uint
  }
)

;; Newsletter source tracking
(define-map source-registry
  { source: (string-ascii 100) }
  {
    newsletter-count: uint,
    last-received: uint,
    active: bool
  }
)

;; Read-only functions

;; Get newsletter details
(define-read-only (get-newsletter (newsletter-id uint))
  (ok (map-get? newsletters { newsletter-id: newsletter-id }))
)

;; Get digest details
(define-read-only (get-digest (digest-id uint))
  (ok (map-get? digests { digest-id: digest-id }))
)

;; Get user subscription info
(define-read-only (get-user-subscriptions (user principal))
  (ok (map-get? user-subscriptions { user: user }))
)

;; Get category statistics
(define-read-only (get-category-stats (category (string-ascii 50)))
  (ok (map-get? category-stats { category: category }))
)

;; Get source information
(define-read-only (get-source-info (source (string-ascii 100)))
  (ok (map-get? source-registry { source: source }))
)

;; Get total newsletters
(define-read-only (get-total-newsletters)
  (ok (var-get total-newsletters))
)

;; Get total digests
(define-read-only (get-total-digests)
  (ok (var-get total-digests))
)

;; Check if contract is active
(define-read-only (is-active)
  (ok (var-get contract-active))
)

;; Get newsletter from digest at position
(define-read-only (get-digest-newsletter (digest-id uint) (position uint))
  (ok (map-get? digest-newsletters { digest-id: digest-id, position: position }))
)

;; Calculate aggregation rate
(define-read-only (get-aggregation-rate)
  (let
    (
      (total (var-get total-newsletters))
      (digest-count (var-get total-digests))
    )
    (if (> total u0)
      (ok (/ (* digest-count u100) total))
      (ok u0)
    )
  )
)

;; Public functions

;; Add new newsletter to system
(define-public (add-newsletter 
    (title (string-ascii 100)) 
    (source (string-ascii 100)) 
    (category (string-ascii 50))
  )
  (let
    (
      (newsletter-id (var-get next-newsletter-id))
    )
    (asserts! (var-get contract-active) err-owner-only)
    (asserts! (> (len title) u0) err-invalid-newsletter)
    
    ;; Create newsletter entry
    (map-set newsletters
      { newsletter-id: newsletter-id }
      {
        owner: tx-sender,
        title: title,
        source: source,
        category: category,
        timestamp: stacks-block-height,
        aggregated: false,
        digest-id: none
      }
    )
    
    ;; Update statistics
    (update-source-registry source)
    (update-category-stats category false)
    (update-user-stats tx-sender false)
    
    ;; Increment counters
    (var-set total-newsletters (+ (var-get total-newsletters) u1))
    (var-set next-newsletter-id (+ newsletter-id u1))
    
    (ok newsletter-id)
  )
)

;; Create digest from multiple newsletters
(define-public (create-digest
    (title (string-ascii 100))
    (summary (string-ascii 500))
    (newsletter-ids (list 10 uint))
  )
  (let
    (
      (digest-id (var-get next-digest-id))
      (newsletter-count (len newsletter-ids))
    )
    (asserts! (var-get contract-active) err-owner-only)
    (asserts! (> newsletter-count u0) err-invalid-digest)
    (asserts! (<= newsletter-count MAX-NEWSLETTERS-PER-DIGEST) err-max-newsletters)
    
    ;; Create digest entry
    (map-set digests
      { digest-id: digest-id }
      {
        creator: tx-sender,
        title: title,
        newsletter-count: newsletter-count,
        created-at: stacks-block-height,
        summary: summary,
        read-status: false
      }
    )
    
    ;; Associate newsletters with digest
    (map mark-newsletter-aggregated newsletter-ids)
    
    ;; Update user statistics
    (update-user-stats tx-sender true)
    
    ;; Increment counters
    (var-set total-digests (+ (var-get total-digests) u1))
    (var-set next-digest-id (+ digest-id u1))
    
    (ok digest-id)
  )
)

;; Mark digest as read
(define-public (mark-digest-read (digest-id uint))
  (let
    (
      (digest-data (unwrap! (map-get? digests { digest-id: digest-id }) err-not-found))
    )
    (asserts! (is-eq (get creator digest-data) tx-sender) err-unauthorized)
    
    (map-set digests
      { digest-id: digest-id }
      (merge digest-data { read-status: true })
    )
    
    (ok true)
  )
)

;; Batch add newsletters
(define-public (batch-add-newsletters
    (titles (list 10 (string-ascii 100)))
    (sources (list 10 (string-ascii 100)))
    (categories (list 10 (string-ascii 50)))
  )
  (begin
    (asserts! (var-get contract-active) err-owner-only)
    (asserts! (is-eq (len titles) (len sources)) err-invalid-newsletter)
    (asserts! (is-eq (len titles) (len categories)) err-invalid-newsletter)
    
    (ok true)
  )
)

;; Private functions

;; Mark newsletter as aggregated
(define-private (mark-newsletter-aggregated (newsletter-id uint))
  (match (map-get? newsletters { newsletter-id: newsletter-id })
    newsletter-data 
      (begin
        (map-set newsletters
          { newsletter-id: newsletter-id }
          (merge newsletter-data { aggregated: true })
        )
        true
      )
    false
  )
)

;; Update source registry
(define-private (update-source-registry (source (string-ascii 100)))
  (let
    (
      (current-data (default-to
        { newsletter-count: u0, last-received: u0, active: true }
        (map-get? source-registry { source: source })
      ))
    )
    (map-set source-registry
      { source: source }
      {
        newsletter-count: (+ (get newsletter-count current-data) u1),
        last-received: stacks-block-height,
        active: true
      }
    )
  )
)

;; Update category statistics
(define-private (update-category-stats (category (string-ascii 50)) (aggregated bool))
  (let
    (
      (current-stats (default-to
        { total-count: u0, aggregated-count: u0 }
        (map-get? category-stats { category: category })
      ))
    )
    (map-set category-stats
      { category: category }
      {
        total-count: (+ (get total-count current-stats) u1),
        aggregated-count: (if aggregated
          (+ (get aggregated-count current-stats) u1)
          (get aggregated-count current-stats)
        )
      }
    )
  )
)

;; Update user statistics
(define-private (update-user-stats (user principal) (is-digest bool))
  (let
    (
      (current-stats (default-to
        { total-newsletters: u0, total-digests: u0, last-aggregation: u0, unread-count: u0 }
        (map-get? user-subscriptions { user: user })
      ))
    )
    (map-set user-subscriptions
      { user: user }
      {
        total-newsletters: (if is-digest 
          (get total-newsletters current-stats)
          (+ (get total-newsletters current-stats) u1)
        ),
        total-digests: (if is-digest
          (+ (get total-digests current-stats) u1)
          (get total-digests current-stats)
        ),
        last-aggregation: (if is-digest stacks-block-height (get last-aggregation current-stats)),
        unread-count: (+ (get unread-count current-stats) u1)
      }
    )
  )
)

;; Admin functions

;; Toggle contract active status
(define-public (toggle-contract (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-active active)
    (ok true)
  )
)

;; Update source status
(define-public (update-source-status (source (string-ascii 100)) (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (match (map-get? source-registry { source: source })
      source-data
        (begin
          (map-set source-registry
            { source: source }
            (merge source-data { active: active })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

