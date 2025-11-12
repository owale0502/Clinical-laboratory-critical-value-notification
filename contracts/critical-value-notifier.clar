;; Critical Value Notifier Contract
;; Lab safety platform identifying life-threatening results, notifying providers immediately, and documenting communication

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-RESULT (err u101))
(define-constant ERR-RESULT-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-ACKNOWLEDGED (err u103))
(define-constant ERR-NOTIFICATION-NOT-FOUND (err u104))
(define-constant ERR-INVALID-THRESHOLD (err u105))
(define-constant ERR-INVALID-PROVIDER (err u106))
(define-constant ERR-ALREADY-ESCALATED (err u107))

;; Priority levels
(define-constant PRIORITY-CRITICAL u1)
(define-constant PRIORITY-URGENT u2)
(define-constant PRIORITY-ROUTINE u3)

;; Notification status
(define-constant STATUS-PENDING u1)
(define-constant STATUS-DELIVERED u2)
(define-constant STATUS-ACKNOWLEDGED u3)
(define-constant STATUS-ESCALATED u4)

;; Data Variables
(define-data-var result-counter uint u0)
(define-data-var notification-counter uint u0)
(define-data-var threshold-counter uint u0)
(define-data-var escalation-timeout uint u3600) ;; 1 hour in seconds

;; Data Maps

;; Critical thresholds by test type
(define-map critical-thresholds
  { test-type: (string-ascii 50) }
  {
    min-critical-value: uint,
    max-critical-value: uint,
    priority: uint,
    active: bool,
    created-at: uint
  }
)

;; Laboratory results
(define-map lab-results
  { result-id: uint }
  {
    test-type: (string-ascii 50),
    test-value: uint,
    patient-hash: (buff 32),
    ordering-provider: principal,
    laboratory-tech: principal,
    is-critical: bool,
    priority: uint,
    timestamp: uint,
    result-status: (string-ascii 20)
  }
)

;; Notifications
(define-map notifications
  { notification-id: uint }
  {
    result-id: uint,
    provider: principal,
    dispatch-time: uint,
    delivery-time: (optional uint),
    acknowledgment-time: (optional uint),
    status: uint,
    contact-method: (string-ascii 30),
    attempts: uint,
    escalated: bool
  }
)

;; Provider acknowledgments
(define-map acknowledgments
  { notification-id: uint }
  {
    provider: principal,
    acknowledged-at: uint,
    action-taken: (string-ascii 200),
    follow-up-required: bool,
    notes: (string-ascii 500)
  }
)

;; Response time tracking
(define-map response-metrics
  { result-id: uint }
  {
    time-to-notification: uint,
    time-to-acknowledgment: (optional uint),
    total-attempts: uint,
    escalation-count: uint,
    compliance-met: bool
  }
)

;; Authorized laboratory personnel
(define-map authorized-lab-staff
  { staff-member: principal }
  { authorized: bool, role: (string-ascii 30), added-at: uint }
)

;; Provider registry
(define-map registered-providers
  { provider: principal }
  {
    active: bool,
    primary-contact: (string-ascii 50),
    backup-contact: (string-ascii 50),
    specialty: (string-ascii 50),
    registered-at: uint
  }
)

;; Escalation records
(define-map escalations
  { notification-id: uint }
  {
    escalated-to: principal,
    escalated-at: uint,
    reason: (string-ascii 200),
    resolved: bool
  }
)

;; Read-only functions

(define-read-only (get-result (result-id uint))
  (map-get? lab-results { result-id: result-id })
)

(define-read-only (get-notification (notification-id uint))
  (map-get? notifications { notification-id: notification-id })
)

(define-read-only (get-acknowledgment (notification-id uint))
  (map-get? acknowledgments { notification-id: notification-id })
)

(define-read-only (get-critical-threshold (test-type (string-ascii 50)))
  (map-get? critical-thresholds { test-type: test-type })
)

(define-read-only (get-response-metrics (result-id uint))
  (map-get? response-metrics { result-id: result-id })
)

(define-read-only (is-authorized-staff (staff principal))
  (default-to false (get authorized (map-get? authorized-lab-staff { staff-member: staff })))
)

(define-read-only (get-provider-info (provider principal))
  (map-get? registered-providers { provider: provider })
)

(define-read-only (get-escalation (notification-id uint))
  (map-get? escalations { notification-id: notification-id })
)

(define-read-only (get-result-counter)
  (ok (var-get result-counter))
)

(define-read-only (get-notification-counter)
  (ok (var-get notification-counter))
)

(define-read-only (calculate-response-time (dispatch-time uint) (ack-time uint))
  (ok (- ack-time dispatch-time))
)

;; Public functions

;; Initialize contract owner as authorized
(define-public (initialize-owner)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-lab-staff
      { staff-member: CONTRACT-OWNER }
      { authorized: true, role: "administrator", added-at: burn-block-height }
    ))
  )
)

;; Register critical threshold for test type
(define-public (register-threshold (test-type (string-ascii 50)) (min-value uint) (max-value uint) (priority uint))
  (begin
    (asserts! (is-authorized-staff tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (<= min-value max-value) ERR-INVALID-THRESHOLD)
    (asserts! (or (is-eq priority PRIORITY-CRITICAL) (is-eq priority PRIORITY-URGENT) (is-eq priority PRIORITY-ROUTINE)) ERR-INVALID-THRESHOLD)
    (ok (map-set critical-thresholds
      { test-type: test-type }
      {
        min-critical-value: min-value,
        max-critical-value: max-value,
        priority: priority,
        active: true,
        created-at: burn-block-height
      }
    ))
  )
)

;; Register laboratory result
(define-public (register-result 
  (test-type (string-ascii 50))
  (test-value uint)
  (patient-hash (buff 32))
  (ordering-provider principal)
  (result-status (string-ascii 20)))
  (let
    (
      (new-result-id (+ (var-get result-counter) u1))
      (threshold-data (unwrap! (get-critical-threshold test-type) ERR-INVALID-RESULT))
      (is-critical-result (or (<= test-value (get min-critical-value threshold-data)) (>= test-value (get max-critical-value threshold-data))))
      (result-priority (if is-critical-result (get priority threshold-data) PRIORITY-ROUTINE))
    )
    (asserts! (is-authorized-staff tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get active threshold-data) ERR-INVALID-RESULT)
    
    (map-set lab-results
      { result-id: new-result-id }
      {
        test-type: test-type,
        test-value: test-value,
        patient-hash: patient-hash,
        ordering-provider: ordering-provider,
        laboratory-tech: tx-sender,
        is-critical: is-critical-result,
        priority: result-priority,
        timestamp: burn-block-height,
        result-status: result-status
      }
    )
    
    (var-set result-counter new-result-id)
    
    ;; If critical, automatically create notification
    (if is-critical-result
      (begin
        (try! (create-notification new-result-id ordering-provider "primary-contact"))
        true
      )
      true
    )
    
    (ok new-result-id)
  )
)

;; Create notification for provider
(define-public (create-notification (result-id uint) (provider principal) (contact-method (string-ascii 30)))
  (let
    (
      (result-data (unwrap! (get-result result-id) ERR-RESULT-NOT-FOUND))
      (new-notification-id (+ (var-get notification-counter) u1))
      (provider-info (unwrap! (get-provider-info provider) ERR-INVALID-PROVIDER))
    )
    (asserts! (is-authorized-staff tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get is-critical result-data) ERR-INVALID-RESULT)
    (asserts! (get active provider-info) ERR-INVALID-PROVIDER)
    
    (map-set notifications
      { notification-id: new-notification-id }
      {
        result-id: result-id,
        provider: provider,
        dispatch-time: burn-block-height,
        delivery-time: none,
        acknowledgment-time: none,
        status: STATUS-PENDING,
        contact-method: contact-method,
        attempts: u1,
        escalated: false
      }
    )
    
    (var-set notification-counter new-notification-id)
    
    ;; Initialize response metrics
    (map-set response-metrics
      { result-id: result-id }
      {
        time-to-notification: (- burn-block-height (get timestamp result-data)),
        time-to-acknowledgment: none,
        total-attempts: u1,
        escalation-count: u0,
        compliance-met: false
      }
    )
    
    (ok new-notification-id)
  )
)

;; Acknowledge notification
(define-public (acknowledge-notification 
  (notification-id uint)
  (action-taken (string-ascii 200))
  (follow-up-required bool)
  (notes (string-ascii 500)))
  (let
    (
      (notification-data (unwrap! (get-notification notification-id) ERR-NOTIFICATION-NOT-FOUND))
      (result-id (get result-id notification-data))
      (metrics (unwrap! (get-response-metrics result-id) ERR-RESULT-NOT-FOUND))
      (response-time (- burn-block-height (get dispatch-time notification-data)))
    )
    (asserts! (is-eq tx-sender (get provider notification-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (get acknowledgment-time notification-data)) ERR-ALREADY-ACKNOWLEDGED)
    
    ;; Update notification status
    (map-set notifications
      { notification-id: notification-id }
      (merge notification-data {
        acknowledgment-time: (some burn-block-height),
        status: STATUS-ACKNOWLEDGED
      })
    )
    
    ;; Record acknowledgment details
    (map-set acknowledgments
      { notification-id: notification-id }
      {
        provider: tx-sender,
        acknowledged-at: burn-block-height,
        action-taken: action-taken,
        follow-up-required: follow-up-required,
        notes: notes
      }
    )
    
    ;; Update metrics
    (map-set response-metrics
      { result-id: result-id }
      (merge metrics {
        time-to-acknowledgment: (some response-time),
        compliance-met: (<= response-time (var-get escalation-timeout))
      })
    )
    
    (ok true)
  )
)

;; Escalate notification
(define-public (escalate-notification (notification-id uint) (escalate-to principal) (reason (string-ascii 200)))
  (let
    (
      (notification-data (unwrap! (get-notification notification-id) ERR-NOTIFICATION-NOT-FOUND))
      (result-id (get result-id notification-data))
      (metrics (unwrap! (get-response-metrics result-id) ERR-RESULT-NOT-FOUND))
    )
    (asserts! (is-authorized-staff tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (get acknowledgment-time notification-data)) ERR-ALREADY-ACKNOWLEDGED)
    (asserts! (not (get escalated notification-data)) ERR-ALREADY-ESCALATED)
    
    ;; Update notification
    (map-set notifications
      { notification-id: notification-id }
      (merge notification-data {
        status: STATUS-ESCALATED,
        escalated: true,
        attempts: (+ (get attempts notification-data) u1)
      })
    )
    
    ;; Record escalation
    (map-set escalations
      { notification-id: notification-id }
      {
        escalated-to: escalate-to,
        escalated-at: burn-block-height,
        reason: reason,
        resolved: false
      }
    )
    
    ;; Update metrics
    (map-set response-metrics
      { result-id: result-id }
      (merge metrics {
        escalation-count: (+ (get escalation-count metrics) u1)
      })
    )
    
    (ok true)
  )
)

;; Register provider
(define-public (register-provider 
  (provider principal)
  (primary-contact (string-ascii 50))
  (backup-contact (string-ascii 50))
  (specialty (string-ascii 50)))
  (begin
    (asserts! (is-authorized-staff tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set registered-providers
      { provider: provider }
      {
        active: true,
        primary-contact: primary-contact,
        backup-contact: backup-contact,
        specialty: specialty,
        registered-at: burn-block-height
      }
    ))
  )
)

;; Authorize laboratory staff
(define-public (authorize-staff (staff principal) (role (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set authorized-lab-staff
      { staff-member: staff }
      { authorized: true, role: role, added-at: burn-block-height }
    ))
  )
)

;; Deactivate provider
(define-public (deactivate-provider (provider principal))
  (let
    (
      (provider-data (unwrap! (get-provider-info provider) ERR-INVALID-PROVIDER))
    )
    (asserts! (is-authorized-staff tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set registered-providers
      { provider: provider }
      (merge provider-data { active: false })
    ))
  )
)

;; Update escalation timeout
(define-public (set-escalation-timeout (new-timeout uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (var-set escalation-timeout new-timeout))
  )
)

;; title: critical-value-notifier
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

