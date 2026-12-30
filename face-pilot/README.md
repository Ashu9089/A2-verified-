# IN-LIST Face Scan — isolated, optional pilot

This is a pilot, not live punch IN/OUT or payroll authorization. The pilot
does not create or modify attendance. Keep biometric, GPS, QR and approved
manual methods available. No employee or patient face is included in
source, tests, demo or repository.

## Included

- Master Developer: company Ultra Controls -> Face Scan pilot permissions:
  all-staff default OFF, individual Allow/Deny/Inherit, Owner enrollment gate.
- Owner: More -> Face Scan pilot: branch-scoped HR/Admin and reporting-team
  Incharge enrollment delegation; Employee ID/name search and supervised camera
  enrollment. Employee must personally consent first. Owner/Master may delete
  encrypted templates after a documented request; staff may revoke consent
  and delete their own template. No gallery enrollment.
- Staff mobile home: raised round Face Scan above date/time and IN/OUT card,
  rendered only when staff permission AND pilot verifier readiness are true.
  Server verifies geographic radius before issuing the one-use challenge.
  Camera frames, random head-turn order, one visible face, anti-spoof
  score, and 1:1 match against only the logged-in employee's template.
- Minimum 0.93 raw cosine similarity and separate 0.90 model liveness score
  in this strict pilot. Neither means 93% or 90% real-world reliability.
  They require calibration; 0.93 may reject legitimate staff.
- AES-256-GCM encrypted 128-dimensional template, with company/person/version
  authenticated encryption context. No template download by staff/Owner/Developer.
  Frames held in memory only, not persisted. No Supabase privileged key or
  employee JWT is transmitted to the model host.
- Attempt expiry, replay denial, rate limit, live permission/consent recheck,
  timed pilot expiry, and service-only cleanup for expired pilots.

## Engine / model notices

Inference runs in the user's isolated server, not a paid face API.

- OpenCV Zoo YuNet/SFace models (model-specific license directories):
  https://github.com/opencv/opencv_zoo
- Intel Open Model Zoo anti-spoof-mn3 (original model MIT):
  https://github.com/openvinotoolkit/open_model_zoo/tree/master/models/public/anti-spoof-mn3

Pinned model SHA-256 hashes validate downloads. Model weights are not committed.
Review terms and training-data rights before commercial deployment. Passive
anti-spoof and head-turn prompts may reduce ordinary printed-photo attacks
but cannot guarantee rejection of screen replays, masks or injected video.
No physical camera, bona fide staff, real impostor or print/replay field validation
has been conducted. Failures must not penalize employees; keep human review.

## Isolated hosting / activation checklist

1. Build the separate service under the user's trial/free hosting allowance.
   Do not modify existing MySQL or biometric connector. Set FACE_RELAY_SECRET
   (random >= 40 chars) and FACE_TEMPLATE_KEY (32 random bytes, base64);
   store in sealed server variables, not source or logs.
2. Configure a separate Supabase Edge function inlist-v2-face-pilot with
   INLIST_FACE_PILOT_URL and INLIST_FACE_RELAY_SECRET. Supabase owns the
   user JWT check and service-role claim/finalize. Only the authenticated relay
   calls the model service. No cross-company matching.
3. Apply reviewed SQL migration only after approval. Every company is OFF
   by absence of policy row; server-ready is false. No staff photos are
   collected merely by publishing the controls.
4. Obtain voluntary consent of a pilot participant with a supervised test
   face; check lighting, pose, genuine and consenting unrelated test subjects,
   photo/screen/replay rejection and false rejects. Activate only the authorized
   company and staff participant; set service_ready=true and a short pilot_until
   deadline after server/UI tests. No attendance data is written.
5. After expiry run service-only inlist_v2_face_pilot_purge_expired();
   stop the model service to avoid draining credits.
6. After field testing and calibrated thresholds, review a separate audited
   atomic attendance write, with current geofence, roster-directed IN/OUT,
   server-side verifier attestation, replay prevention, source tracking and
   payroll review. Do not introduce attendance writes in this pilot.

## Local tests

FACE_MODEL_DIR=/models python model-test.py (install pinned dependencies and
download models first). node schema-smoke.mjs (with @electric-sql/pglite installed).
No real employee photos or records are needed. UI uses fabricated staff identity.
For pilot server: uvicorn service:app --port 8080 --no-access-log.
