import * as functions from "firebase-functions";
import * as admin from "firebase-admin";

admin.initializeApp();
const db = admin.firestore();

// ---------------------------------------------------------------------------
// Interfaces
// ---------------------------------------------------------------------------

interface AcceptOfferInput {
  offerId: string;
}

interface PayToEscrowInput {
  dealId: string;
}

interface VerifyPickupOtpInput {
  dealId: string;
  inputOtp: string;
}

interface VerifyDeliveryOtpInput {
  dealId: string;
  inputOtp: string;
}

interface CancelDealInput {
  dealId: string;
  reason?: string;
}

interface ApproveIdentityInput {
  userId: string;
}

interface VerifyDeliveryInput {
  deliveryId: string;
  inputPin: string;
}

interface HoldEscrowInput {
  deliveryId: string;
  senderId: string;
  amount: number;
}

interface TopUpWalletInput {
  userId: string;
  amount: number;
}

interface ResolveDisputeInput {
  deliveryId: string;
  resolution: "refundSender" | "payoutTraveller";
  adminNotes: string;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function generate4DigitOtp(): string {
  return Math.floor(1000 + Math.random() * 9000).toString();
}

// ---------------------------------------------------------------------------
// Cloud Functions: Offer & Deal Lifecycle (Part 1.4 & 1.6)
// ---------------------------------------------------------------------------

/**
 * Atomic Offer Acceptance:
 * Locks offer, creates authoritative Deal, reserves traveller capacity (kg),
 * marks parcel as matched, and invalidates other pending offers on the parcel.
 */
export const acceptOffer = functions.https.onCall(
  async (data: AcceptOfferInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required to accept an offer.");
    }

    const { offerId } = data;
    if (!offerId) {
      throw new functions.https.HttpsError("invalid-argument", "Valid offerId is required.");
    }

    return await db.runTransaction(async (transaction) => {
      const offerRef = db.collection("offers").doc(offerId);
      const offerDoc = await transaction.get(offerRef);

      if (!offerDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Offer not found.");
      }

      const offer = offerDoc.data()!;

      // Verify offer state
      if (offer.status !== "proposed") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Offer cannot be accepted in status: ${offer.status}`
        );
      }

      // Check offer expiration
      const now = new Date();
      if (offer.expiresAt) {
        const expiresAt = offer.expiresAt.toDate ? offer.expiresAt.toDate() : new Date(offer.expiresAt);
        if (now > expiresAt) {
          transaction.update(offerRef, { status: "expired" });
          throw new functions.https.HttpsError("failed-precondition", "This offer proposal has expired (48h limit).");
        }
      }

      // Proposer cannot accept their own proposal: only recipient can accept
      const callerId = context.auth!.uid;
      const lastProposedBy = offer.lastProposedBy || offer.senderId;
      if (callerId === lastProposedBy && !context.auth!.token.admin) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "You cannot accept your own proposal. Awaiting counterparty acceptance."
        );
      }

      // Verify caller is one of the participants
      if (callerId !== offer.senderId && callerId !== offer.travellerId && !context.auth!.token.admin) {
        throw new functions.https.HttpsError("permission-denied", "Unauthorized caller for this offer.");
      }

      // Verify sender is not traveller
      if (offer.senderId === offer.travellerId) {
        throw new functions.https.HttpsError("failed-precondition", "Sender and Traveller cannot be the same user.");
      }

      // Fetch Parcel
      const parcelRef = db.collection("parcels").doc(offer.parcelId);
      const parcelDoc = await transaction.get(parcelRef);
      if (!parcelDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Parcel referenced in offer not found.");
      }
      const parcel = parcelDoc.data()!;
      if (parcel.status !== "open") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Parcel is not available for agreement (status: ${parcel.status}).`
        );
      }

      // Fetch Trip
      const tripRef = db.collection("trips").doc(offer.tripId);
      const tripDoc = await transaction.get(tripRef);
      if (!tripDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Trip referenced in offer not found.");
      }
      const trip = tripDoc.data()!;
      if (trip.status !== "open") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Trip is not open for booking (status: ${trip.status}).`
        );
      }

      // Verify trip capacity
      const parcelWeight = Number(parcel.weightKg || 0);
      const tripCapacity = Number(trip.capacityKg || 0);
      const bookedKg = Number(trip.bookedKg || 0);
      const remainingCapacity = tripCapacity - bookedKg;

      if (parcelWeight > remainingCapacity) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Trip does not have enough capacity. Needed: ${parcelWeight}kg, available: ${remainingCapacity}kg.`
        );
      }

      // Generate secure 4-digit numeric OTPs
      const pickupOtp = generate4DigitOtp();
      const deliveryOtp = generate4DigitOtp();

      // Payment deadline: 24 hours from now
      const paymentDeadline = new Date(now.getTime() + 24 * 60 * 60 * 1000);
      const dealRef = db.collection("deals").doc();

      // Create Deal
      transaction.set(dealRef, {
        id: dealRef.id,
        offerId: offerId,
        parcelId: offer.parcelId,
        tripId: offer.tripId,
        senderId: offer.senderId,
        senderName: offer.senderName || parcel.senderName || "Sender",
        travellerId: offer.travellerId,
        travellerName: offer.travellerName || trip.travellerName || "Traveller",
        parcelTitle: parcel.title || "Parcel",
        fromDistrict: parcel.fromDistrict || trip.fromDistrict,
        toDistrict: parcel.toDistrict || trip.toDistrict,
        agreedPrice: Number(offer.price),
        agreedTerms: offer.agreedTerms || {},
        status: "agreed",
        pickupOtp,
        deliveryOtp,
        pickupAttempts: 0,
        deliveryAttempts: 0,
        paymentDeadline: admin.firestore.Timestamp.fromDate(paymentDeadline),
        agreedAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // Update Offer
      transaction.update(offerRef, {
        status: "accepted",
        acceptedAt: admin.firestore.FieldValue.serverTimestamp(),
        dealId: dealRef.id,
      });

      // Update Parcel: status = matched, attach dealId
      transaction.update(parcelRef, {
        status: "matched",
        matchedTripId: tripRef.id,
        dealId: dealRef.id,
      });

      // Update Trip: reserve capacity
      const newBookedKg = bookedKg + parcelWeight;
      const isTripFull = newBookedKg >= tripCapacity;
      transaction.update(tripRef, {
        bookedKg: newBookedKg,
        status: isTripFull ? "full" : "open",
      });

      return {
        success: true,
        dealId: dealRef.id,
        paymentDeadline: paymentDeadline.toISOString(),
      };
    });
  }
);

/**
 * Escrow Payment (agreed -> escrowed):
 * Sender pays agreedPrice from wallet balance to escrow within 24h window.
 */
export const payToEscrow = functions.https.onCall(
  async (data: PayToEscrowInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required to pay escrow.");
    }

    const { dealId } = data;
    if (!dealId) {
      throw new functions.https.HttpsError("invalid-argument", "Valid dealId is required.");
    }

    return await db.runTransaction(async (transaction) => {
      const dealRef = db.collection("deals").doc(dealId);
      const dealDoc = await transaction.get(dealRef);

      if (!dealDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Deal not found.");
      }

      const deal = dealDoc.data()!;

      // Caller must be sender
      if (context.auth!.uid !== deal.senderId && !context.auth!.token.admin) {
        throw new functions.https.HttpsError("permission-denied", "Only the sender can fund escrow for this deal.");
      }

      if (deal.status !== "agreed") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Cannot fund escrow for deal in status: ${deal.status}. Expected agreed.`
        );
      }

      // Check payment deadline (24 hours)
      const now = new Date();
      const deadline = deal.paymentDeadline?.toDate
        ? deal.paymentDeadline.toDate()
        : new Date(deal.paymentDeadline);

      if (now > deadline) {
        // Expired deal: release reserved capacity and set parcel to open
        transaction.update(dealRef, { status: "expired" });
        const parcelRef = db.collection("parcels").doc(deal.parcelId);
        transaction.update(parcelRef, { status: "open", matchedTripId: null, dealId: null });

        const tripRef = db.collection("trips").doc(deal.tripId);
        const tripDoc = await transaction.get(tripRef);
        if (tripDoc.exists) {
          const trip = tripDoc.data()!;
          const parcelDoc = await transaction.get(parcelRef);
          const weight = Number(parcelDoc.data()?.weightKg || 0);
          const newBooked = Math.max(0, Number(trip.bookedKg || 0) - weight);
          transaction.update(tripRef, { bookedKg: newBooked, status: "open" });
        }

        throw new functions.https.HttpsError("failed-precondition", "Payment window (24h) has expired. Deal cancelled.");
      }

      // Wallet deduction & escrow lock
      const amount = Number(deal.agreedPrice);
      const senderWalletRef = db.collection("users").doc(deal.senderId).collection("wallet").doc("ledger");
      const senderWalletDoc = await transaction.get(senderWalletRef);

      const balance = senderWalletDoc.exists ? (senderWalletDoc.data()!.balance || 0) : 0;
      const escrow = senderWalletDoc.exists ? (senderWalletDoc.data()!.escrow || 0) : 0;

      if (balance < amount) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Insufficient wallet balance (৳${balance}). Required: ৳${amount}. Please top up your wallet.`
        );
      }

      transaction.set(
        senderWalletRef,
        {
          balance: balance - amount,
          escrow: escrow + amount,
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      // Ledger transaction record
      const txRef = db.collection("users").doc(deal.senderId).collection("wallet_transactions").doc();
      transaction.set(txRef, {
        type: "escrow_hold",
        amount: -amount,
        referenceId: dealId,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // Update Deal state
      transaction.update(dealRef, {
        status: "escrowed",
        escrowedAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // Update Parcel state to inTransit
      const parcelRef = db.collection("parcels").doc(deal.parcelId);
      transaction.update(parcelRef, {
        status: "inTransit",
      });

      return {
        success: true,
        dealId,
        status: "escrowed",
        remainingBalance: balance - amount,
        escrowLocked: escrow + amount,
      };
    });
  }
);

/**
 * Verify Pickup OTP (escrowed -> pickedUp):
 * Sender shows 4-digit pickup OTP to traveller at parcel handover.
 * Traveller submits it in app. Max 5 attempts enforced.
 */
export const verifyPickupOtp = functions.https.onCall(
  async (data: VerifyPickupOtpInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required.");
    }

    const { dealId, inputOtp } = data;
    if (!dealId || !inputOtp || inputOtp.trim().length !== 4) {
      throw new functions.https.HttpsError("invalid-argument", "Valid dealId and 4-digit OTP required.");
    }

    return await db.runTransaction(async (transaction) => {
      const dealRef = db.collection("deals").doc(dealId);
      const dealDoc = await transaction.get(dealRef);

      if (!dealDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Deal not found.");
      }

      const deal = dealDoc.data()!;

      // Only traveller can submit pickup OTP
      if (context.auth!.uid !== deal.travellerId && !context.auth!.token.admin) {
        throw new functions.https.HttpsError("permission-denied", "Only the assigned traveller can submit the pickup OTP.");
      }

      if (deal.status !== "escrowed") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Cannot verify pickup for deal in status: ${deal.status}. Expected escrowed.`
        );
      }

      const attempts = Number(deal.pickupAttempts || 0);
      if (attempts >= 5) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "Maximum pickup OTP attempts (5) reached. Deal is locked."
        );
      }

      if (deal.pickupOtp !== inputOtp.trim()) {
        const nextAttempts = attempts + 1;
        const isDisputed = nextAttempts >= 5;
        transaction.update(dealRef, {
          pickupAttempts: nextAttempts,
          ...(isDisputed ? { status: "disputed", disputeReason: "Maximum pickup OTP attempts exceeded" } : {}),
        });

        throw new functions.https.HttpsError(
          "permission-denied",
          isDisputed
            ? "Invalid pickup OTP. Maximum attempts exceeded. Deal moved to dispute."
            : `Invalid pickup OTP. Attempt ${nextAttempts} of 5.`
        );
      }

      // Valid OTP: transition to pickedUp
      transaction.update(dealRef, {
        status: "pickedUp",
        pickedUpAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      return {
        success: true,
        dealId,
        status: "pickedUp",
      };
    });
  }
);

/**
 * Verify Delivery OTP (pickedUp -> delivered -> released):
 * Receiver gives 4-digit delivery OTP to traveller at final delivery.
 * Traveller submits it. Settle escrow: releases to traveller wallet. Max 5 attempts enforced.
 */
export const verifyDeliveryOtp = functions.https.onCall(
  async (data: VerifyDeliveryOtpInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required.");
    }

    const { dealId, inputOtp } = data;
    if (!dealId || !inputOtp || inputOtp.trim().length !== 4) {
      throw new functions.https.HttpsError("invalid-argument", "Valid dealId and 4-digit OTP required.");
    }

    return await db.runTransaction(async (transaction) => {
      const dealRef = db.collection("deals").doc(dealId);
      const dealDoc = await transaction.get(dealRef);

      if (!dealDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Deal not found.");
      }

      const deal = dealDoc.data()!;

      // Only traveller can submit delivery OTP
      if (context.auth!.uid !== deal.travellerId && !context.auth!.token.admin) {
        throw new functions.https.HttpsError("permission-denied", "Only the assigned traveller can submit the delivery OTP.");
      }

      if (deal.status !== "pickedUp") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Cannot verify delivery for deal in status: ${deal.status}. Expected pickedUp.`
        );
      }

      const attempts = Number(deal.deliveryAttempts || 0);
      if (attempts >= 5) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "Maximum delivery OTP attempts (5) reached. Deal is locked."
        );
      }

      if (deal.deliveryOtp !== inputOtp.trim()) {
        const nextAttempts = attempts + 1;
        const isDisputed = nextAttempts >= 5;
        transaction.update(dealRef, {
          deliveryAttempts: nextAttempts,
          ...(isDisputed ? { status: "disputed", disputeReason: "Maximum delivery OTP attempts exceeded" } : {}),
        });

        throw new functions.https.HttpsError(
          "permission-denied",
          isDisputed
            ? "Invalid delivery OTP. Maximum attempts exceeded. Deal moved to dispute."
            : `Invalid delivery OTP. Attempt ${nextAttempts} of 5.`
        );
      }

      // Valid OTP: transition to released atomically
      const amount = Number(deal.agreedPrice);
      const senderId = deal.senderId;
      const travellerId = deal.travellerId;

      const senderWalletRef = db.collection("users").doc(senderId).collection("wallet").doc("ledger");
      const travellerWalletRef = db.collection("users").doc(travellerId).collection("wallet").doc("ledger");

      const senderWalletDoc = await transaction.get(senderWalletRef);
      const travellerWalletDoc = await transaction.get(travellerWalletRef);

      const senderEscrow = senderWalletDoc.exists ? (senderWalletDoc.data()!.escrow || 0) : 0;
      const travellerBalance = travellerWalletDoc.exists ? (travellerWalletDoc.data()!.balance || 0) : 0;

      // Update Deal
      transaction.update(dealRef, {
        status: "released",
        deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
        releasedAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // Update Parcel
      if (deal.parcelId) {
        transaction.update(db.collection("parcels").doc(deal.parcelId), {
          status: "delivered",
        });
      }

      // Update Wallets
      transaction.set(
        senderWalletRef,
        {
          escrow: Math.max(0, senderEscrow - amount),
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      transaction.set(
        travellerWalletRef,
        {
          balance: travellerBalance + amount,
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      // Ledger entries
      const now = admin.firestore.FieldValue.serverTimestamp();
      const senderTxRef = db.collection("users").doc(senderId).collection("wallet_transactions").doc();
      const travellerTxRef = db.collection("users").doc(travellerId).collection("wallet_transactions").doc();

      transaction.set(senderTxRef, {
        type: "escrow_release",
        amount: -amount,
        referenceId: dealId,
        createdAt: now,
      });

      transaction.set(travellerTxRef, {
        type: "payout",
        amount: amount,
        referenceId: dealId,
        createdAt: now,
      });

      return {
        success: true,
        dealId,
        status: "released",
        payoutAmount: amount,
      };
    });
  }
);

/**
 * Cancel Deal & Enforce Refund / Penalty Matrix (Part 1.6):
 * - Pre-escrow (agreed): Free cancellation for either party.
 * - Post-escrow, pre-pickup (escrowed): Full refund to sender. Traveller receives rating penalty flag if traveller cancels.
 * - Post-pickup: Strictly forbidden. Must open dispute.
 */
export const cancelDeal = functions.https.onCall(
  async (data: CancelDealInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required.");
    }

    const { dealId, reason } = data;
    if (!dealId) {
      throw new functions.https.HttpsError("invalid-argument", "Valid dealId required.");
    }

    return await db.runTransaction(async (transaction) => {
      const dealRef = db.collection("deals").doc(dealId);
      const dealDoc = await transaction.get(dealRef);

      if (!dealDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Deal not found.");
      }

      const deal = dealDoc.data()!;
      const callerId = context.auth!.uid;

      if (callerId !== deal.senderId && callerId !== deal.travellerId && !context.auth!.token.admin) {
        throw new functions.https.HttpsError("permission-denied", "Only participants or admin can cancel a deal.");
      }

      if (deal.status === "pickedUp" || deal.status === "delivered" || deal.status === "released") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "Cannot cancel after parcel is picked up. Please open a dispute instead."
        );
      }

      const parcelRef = db.collection("parcels").doc(deal.parcelId);
      const tripRef = db.collection("trips").doc(deal.tripId);
      const parcelDoc = await transaction.get(parcelRef);
      const tripDoc = await transaction.get(tripRef);

      // Reclaim trip capacity and reset parcel to open
      if (tripDoc.exists && parcelDoc.exists) {
        const parcelWeight = Number(parcelDoc.data()?.weightKg || 0);
        const booked = Number(tripDoc.data()?.bookedKg || 0);
        const newBooked = Math.max(0, booked - parcelWeight);
        transaction.update(tripRef, { bookedKg: newBooked, status: "open" });
      }
      if (parcelDoc.exists) {
        transaction.update(parcelRef, { status: "open", matchedTripId: null, dealId: null });
      }

      if (deal.status === "agreed") {
        // Pre-escrow free cancellation
        transaction.update(dealRef, {
          status: "cancelled",
          cancelledBy: callerId,
          cancellationReason: reason || "Cancelled before payment",
          cancelledAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return { success: true, status: "cancelled", refundAmount: 0 };
      }

      if (deal.status === "escrowed") {
        // Post-escrow, pre-pickup: 100% refund to sender
        const amount = Number(deal.agreedPrice);
        const senderWalletRef = db.collection("users").doc(deal.senderId).collection("wallet").doc("ledger");
        const senderWalletDoc = await transaction.get(senderWalletRef);

        const senderBalance = senderWalletDoc.exists ? (senderWalletDoc.data()!.balance || 0) : 0;
        const senderEscrow = senderWalletDoc.exists ? (senderWalletDoc.data()!.escrow || 0) : 0;

        transaction.set(
          senderWalletRef,
          {
            balance: senderBalance + amount,
            escrow: Math.max(0, senderEscrow - amount),
            lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );

        const txRef = db.collection("users").doc(deal.senderId).collection("wallet_transactions").doc();
        transaction.set(txRef, {
          type: "refund",
          amount: amount,
          referenceId: dealId,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });

        // If traveller cancelled, record penalty on traveller profile
        if (callerId === deal.travellerId) {
          const travellerRef = db.collection("users").doc(deal.travellerId);
          transaction.set(
            travellerRef,
            {
              cancellationCount: admin.firestore.FieldValue.increment(1),
              lastCancelledAt: admin.firestore.FieldValue.serverTimestamp(),
            },
            { merge: true }
          );
        }

        transaction.update(dealRef, {
          status: "refunded",
          cancelledBy: callerId,
          cancellationReason: reason || "Cancelled post-escrow",
          cancelledAt: admin.firestore.FieldValue.serverTimestamp(),
        });

        return { success: true, status: "refunded", refundAmount: amount };
      }

      throw new functions.https.HttpsError("failed-precondition", `Unhandled deal status: ${deal.status}`);
    });
  }
);

/**
 * Admin Identity Approval (Part 1.1):
 * Approves a traveller's identity verification request.
 */
export const approveIdentity = functions.https.onCall(
  async (data: ApproveIdentityInput, context) => {
    if (!context.auth || !context.auth.token.admin) {
      throw new functions.https.HttpsError("permission-denied", "Admin privileges required.");
    }

    const { userId } = data;
    if (!userId) {
      throw new functions.https.HttpsError("invalid-argument", "Valid userId required.");
    }

    const userRef = db.collection("users").doc(userId);
    await userRef.set(
      {
        isIdentityApproved: true,
        verified: true,
        identityApprovedAt: admin.firestore.FieldValue.serverTimestamp(),
        identityApprovedBy: context.auth.uid,
      },
      { merge: true }
    );

    return { success: true, userId, isIdentityApproved: true };
  }
);

/**
 * Scheduled/Callable: Expire unpaid deals older than 24h.
 */
export const expireUnpaidDeals = functions.https.onCall(
  async (_data, context) => {
    if (!context.auth || !context.auth.token.admin) {
      throw new functions.https.HttpsError("permission-denied", "Admin privileges required.");
    }

    const now = admin.firestore.Timestamp.now();
    const expiredDealsSnap = await db
      .collection("deals")
      .where("status", "==", "agreed")
      .where("paymentDeadline", "<", now)
      .get();

    let expiredCount = 0;
    for (const dealDoc of expiredDealsSnap.docs) {
      const deal = dealDoc.data();
      await db.runTransaction(async (transaction) => {
        transaction.update(dealDoc.ref, { status: "expired" });

        const parcelRef = db.collection("parcels").doc(deal.parcelId);
        transaction.update(parcelRef, { status: "open", matchedTripId: null, dealId: null });

        const tripRef = db.collection("trips").doc(deal.tripId);
        const tripDoc = await transaction.get(tripRef);
        if (tripDoc.exists) {
          const trip = tripDoc.data()!;
          const parcelDoc = await transaction.get(parcelRef);
          const weight = Number(parcelDoc.data()?.weightKg || 0);
          const newBooked = Math.max(0, Number(trip.bookedKg || 0) - weight);
          transaction.update(tripRef, { bookedKg: newBooked, status: "open" });
        }
      });
      expiredCount++;
    }

    return { success: true, expiredCount };
  }
);

// ---------------------------------------------------------------------------
// Legacy / Shared Helpers
// ---------------------------------------------------------------------------

export const verifyDeliveryPin = functions.https.onCall(
  async (data: VerifyDeliveryInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required to verify delivery PIN.");
    }

    const { deliveryId, inputPin } = data;
    if (!deliveryId || !inputPin || inputPin.length !== 4) {
      throw new functions.https.HttpsError("invalid-argument", "A valid deliveryId and 4-digit PIN must be provided.");
    }

    return await db.runTransaction(async (transaction) => {
      const deliveryRef = db.collection("deliveries").doc(deliveryId);
      const deliveryDoc = await transaction.get(deliveryRef);

      if (!deliveryDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Delivery document not found.");
      }

      const delivery = deliveryDoc.data()!;
      if (delivery.status !== "inTransit") {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Cannot verify delivery with status: ${delivery.status}. Expected inTransit.`
        );
      }

      if (delivery.travellerId !== context.auth!.uid && !context.auth!.token.admin) {
        throw new functions.https.HttpsError(
          "permission-denied",
          "Only the assigned traveller or admin can submit the verification PIN."
        );
      }

      if (delivery.verificationPin !== inputPin.trim()) {
        throw new functions.https.HttpsError(
          "permission-denied",
          "Invalid 4-digit handover PIN. Handover cannot be completed."
        );
      }

      const senderId = delivery.senderId;
      const travellerId = delivery.travellerId;
      const amount = Number(delivery.agreedPrice);

      const senderWalletRef = db.collection("users").doc(senderId).collection("wallet").doc("ledger");
      const travellerWalletRef = db.collection("users").doc(travellerId).collection("wallet").doc("ledger");

      const senderWalletDoc = await transaction.get(senderWalletRef);
      const travellerWalletDoc = await transaction.get(travellerWalletRef);

      const senderEscrow = senderWalletDoc.exists ? (senderWalletDoc.data()!.escrow || 0) : 0;
      const travellerBalance = travellerWalletDoc.exists ? (travellerWalletDoc.data()!.balance || 0) : 0;

      transaction.update(deliveryRef, {
        status: "delivered",
        deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
        isDisputed: false,
      });

      if (delivery.parcelId) {
        transaction.update(db.collection("parcels").doc(delivery.parcelId), {
          status: "delivered",
        });
      }

      transaction.set(
        senderWalletRef,
        {
          escrow: Math.max(0, senderEscrow - amount),
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      transaction.set(
        travellerWalletRef,
        {
          balance: travellerBalance + amount,
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      const now = admin.firestore.FieldValue.serverTimestamp();
      const senderTxRef = db.collection("users").doc(senderId).collection("wallet_transactions").doc();
      const travellerTxRef = db.collection("users").doc(travellerId).collection("wallet_transactions").doc();

      transaction.set(senderTxRef, {
        type: "escrow_release",
        amount: -amount,
        referenceId: deliveryId,
        createdAt: now,
      });

      transaction.set(travellerTxRef, {
        type: "payout",
        amount: amount,
        referenceId: deliveryId,
        createdAt: now,
      });

      return {
        success: true,
        deliveryId,
        status: "delivered",
        payoutAmount: amount,
      };
    });
  }
);

export const holdEscrow = functions.https.onCall(
  async (data: HoldEscrowInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required.");
    }

    const { deliveryId, senderId, amount } = data;
    if (context.auth.uid !== senderId && !context.auth.token.admin) {
      throw new functions.https.HttpsError("permission-denied", "Unauthorized sender identity.");
    }

    return await db.runTransaction(async (transaction) => {
      const walletRef = db.collection("users").doc(senderId).collection("wallet").doc("ledger");
      const walletDoc = await transaction.get(walletRef);

      const currentBalance = walletDoc.exists ? (walletDoc.data()!.balance || 0) : 0;
      const currentEscrow = walletDoc.exists ? (walletDoc.data()!.escrow || 0) : 0;

      if (currentBalance < amount) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          `Insufficient balance (৳${currentBalance}). Required ৳${amount} for escrow lock.`
        );
      }

      transaction.set(
        walletRef,
        {
          balance: currentBalance - amount,
          escrow: currentEscrow + amount,
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      const txRef = db.collection("users").doc(senderId).collection("wallet_transactions").doc();
      transaction.set(txRef, {
        type: "escrow_hold",
        amount: -amount,
        referenceId: deliveryId,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      return { success: true, remainingBalance: currentBalance - amount, escrow: currentEscrow + amount };
    });
  }
);

export const topUpWallet = functions.https.onCall(
  async (data: TopUpWalletInput, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication required.");
    }

    const { userId, amount } = data;
    if (context.auth.uid !== userId && !context.auth.token.admin) {
      throw new functions.https.HttpsError("permission-denied", "Cannot top up another user's balance.");
    }

    if (amount <= 0 || amount > 50000) {
      throw new functions.https.HttpsError("invalid-argument", "Amount must be between 1 and 50,000 BDT.");
    }

    return await db.runTransaction(async (transaction) => {
      const walletRef = db.collection("users").doc(userId).collection("wallet").doc("ledger");
      const walletDoc = await transaction.get(walletRef);
      const balance = walletDoc.exists ? (walletDoc.data()!.balance || 0) : 0;

      transaction.set(
        walletRef,
        {
          balance: balance + amount,
          lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      const txRef = db.collection("users").doc(userId).collection("wallet_transactions").doc();
      transaction.set(txRef, {
        type: "deposit",
        amount: amount,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      return { success: true, newBalance: balance + amount };
    });
  }
);

export const resolveDispute = functions.https.onCall(
  async (data: ResolveDisputeInput, context) => {
    if (!context.auth || !context.auth.token.admin) {
      throw new functions.https.HttpsError("permission-denied", "Admin privileges required.");
    }

    const { deliveryId, resolution, adminNotes } = data;

    return await db.runTransaction(async (transaction) => {
      // Check in deals collection first, then deliveries
      const dealRef = db.collection("deals").doc(deliveryId);
      const dealDoc = await transaction.get(dealRef);

      const targetDoc = dealDoc.exists ? dealDoc : await transaction.get(db.collection("deliveries").doc(deliveryId));

      if (!targetDoc.exists) {
        throw new functions.https.HttpsError("not-found", "Deal or delivery not found.");
      }

      const item = targetDoc.data()!;
      const amount = Number(item.agreedPrice);
      const senderId = item.senderId;
      const travellerId = item.travellerId;

      const senderWalletRef = db.collection("users").doc(senderId).collection("wallet").doc("ledger");
      const travellerWalletRef = db.collection("users").doc(travellerId).collection("wallet").doc("ledger");

      const senderWallet = await transaction.get(senderWalletRef);
      const travellerWallet = await transaction.get(travellerWalletRef);

      const sEscrow = senderWallet.exists ? (senderWallet.data()!.escrow || 0) : 0;
      const sBalance = senderWallet.exists ? (senderWallet.data()!.balance || 0) : 0;
      const tBalance = travellerWallet.exists ? (travellerWallet.data()!.balance || 0) : 0;

      if (resolution === "refundSender") {
        transaction.set(
          senderWalletRef,
          {
            balance: sBalance + amount,
            escrow: Math.max(0, sEscrow - amount),
            lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      } else {
        transaction.set(
          senderWalletRef,
          {
            escrow: Math.max(0, sEscrow - amount),
            lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
        transaction.set(
          travellerWalletRef,
          {
            balance: tBalance + amount,
            lastUpdated: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      }

      transaction.update(targetDoc.ref, {
        status: resolution === "refundSender" ? "cancelled" : "delivered",
        isDisputed: false,
        disputeResolvedAt: admin.firestore.FieldValue.serverTimestamp(),
        disputeResolution: resolution,
        adminNotes: adminNotes,
      });

      return { success: true, deliveryId, resolution };
    });
  }
);
