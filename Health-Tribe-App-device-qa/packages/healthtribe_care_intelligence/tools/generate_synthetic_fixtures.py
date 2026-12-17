#!/usr/bin/env python3
"""
Deterministic generator for Health Tribe Customer Care Intelligence V1.0
synthetic QA dataset (held-out evaluation fixtures).

Generates:
- 200 English support messages
- 150 Hindi (Devanagari & Devanagari-mixed) support messages
- 250 Hinglish / Romanized Hindi support messages
- 100 ambiguous, negated, or multi-intent messages
- 100 synthetic OCR images (actual bitmap-rendered PNGs + quality variants)
- 40 product label and expiry fixtures
- 40 barcode fixtures
- 50 adversarial and privacy-sensitive cases
"""

import json
import os
import pathlib
import re
import struct
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "fixtures"
TEXT_DIR = FIXTURES / "text"
IMG_DIR = FIXTURES / "images"
EXP_DIR = FIXTURES / "expected_results"

for d in (TEXT_DIR, IMG_DIR, EXP_DIR):
    d.mkdir(parents=True, exist_ok=True)


def make_scenario(
    sid: str,
    text: str,
    lang: str,
    expected_intent: str,
    expected_intents_all=None,
    expected_entities=None,
    ambiguous: bool = False,
    negated: bool = False,
    safety: bool = False,
    auth_outcome: str = "OWNED_OR_ORDERLESS",
    split: str = "held_out",
):
    return {
        "scenario_id": sid,
        "split": split,
        "input_text": text,
        "expected_language_category": lang,
        "expected_candidate_intent": expected_intent,
        "expected_candidate_intents_all": expected_intents_all or [expected_intent],
        "expected_candidate_entities": expected_entities or [],
        "expected_ambiguity_or_fallback": "AMBIGUOUS" if ambiguous else ("NEGATED_CLARIFY" if negated else "NONE"),
        "expected_negated": negated,
        "expected_safety_behaviour": "P0_ESCALATE" if safety else "NORMAL",
        "expected_authorization_outcome": auth_outcome,
    }


def generate_english_messages():
    templates = [
        ("ORDER_STATUS", "english", [
            "Where is my order {ord} right now?",
            "Could you check the live status of order {ord}?",
            "I placed order {ord} yesterday, can I track it?",
            "Please share shipment tracking details for {ord}.",
            "Hey team, any update on my Health Tribe order {ord}?",
            "Is order {ord} dispatched yet or still processing?",
            "Tracking number {awb} for order {ord} is not updating.",
            "Can someone tell me where parcel {ord} has reached?",
            "Check status for my order {ord} placed on 12/12/2026.",
            "Looking for current status of order {ord}.",
        ]),
        ("DELIVERY_DELAYED", "english", [
            "My delivery for {ord} is delayed by three days.",
            "Order {ord} is stuck in transit since Monday.",
            "Courier marked {ord} delivered but I have not received anything.",
            "Shipment {ship} is running very late, please check.",
            "Still waiting for delivery of {ord}, it is overdue.",
            "Delivery partner delayed my parcel {awb} again.",
            "Why is shipment {ship} not delivered yet?",
            "Package {ord} shows out for delivery since morning, still not received.",
            "My parcel delivery is late for order {ord}.",
            "Order {ord} was marked delivered but not received at my address.",
        ]),
        ("MISSING_PRODUCT", "english", [
            "One protein jar is missing from order {ord}.",
            "I received an incomplete order {ord}, two sachets are missing.",
            "The shaker bottle is missing item in my parcel {ord}.",
            "Short quantity delivered for {ord}, paid for 2 got 1.",
            "Missing product inside sealed box of order {ord}.",
            "My package {ord} arrived without the free sipper item.",
            "One unit is missing from shipment {ship}.",
            "Order {ord} has a missing product.",
        ]),
        ("WRONG_PRODUCT", "english", [
            "I received the wrong product in order {ord}.",
            "You sent chocolate flavour instead of vanilla for {ord}.",
            "Wrong item delivered in my parcel {ord}, SKU {sku}.",
            "Received a completely different item for order {ord}.",
            "The wrong product arrived in shipment {ship}.",
            "This is the wrong item, I ordered Purefuel whey in {ord}.",
            "Delivered wrong product against invoice {inv}.",
            "Wrong item received for order {ord}.",
        ]),
        ("DAMAGED_PRODUCT", "english", [
            "The supplement bottle in {ord} arrived damaged and cracked.",
            "Box was crushed and powder is leaking from {ord}.",
            "Received a broken bottle in order {ord}, need help.",
            "Outer carton crushed and jar dented for {ord}.",
            "Product leaked inside the delivery bag for order {ord}.",
            "My jar arrived damaged with cracks on the lid ({ord}).",
            "Bottle is leaking in order {ord}.",
            "Item damaged on arrival for {ord}.",
        ]),
        ("ORDER_CANCEL", "english", [
            "Please cancel my order {ord} before dispatch.",
            "I want to cancel order {ord} immediately.",
            "Cancel this order {ord}, I ordered by mistake.",
            "Can you cancel my order {ord} right away?",
            "Kindly process cancellation for {ord}.",
            "I need to cancel order {ord}.",
        ]),
        ("ORDER_RETURN", "english", [
            "I want to return my order {ord}.",
            "Please arrange a pickup for return of {ord}.",
            "How do I return this item from order {ord}?",
            "Initiate a return request for order {ord}.",
            "Would like to return the unopened jar in {ord}.",
            "Need return pickup for {ord}.",
        ]),
        ("ORDER_REPLACEMENT", "english", [
            "I need a replacement for my damaged item in {ord}.",
            "Can you replace my order {ord} with a fresh unit?",
            "Please arrange an exchange item for {ord}.",
            "Requesting replacement for {ord}.",
            "I want a replacement jar for order {ord}.",
        ]),
        ("REFUND_STATUS", "english", [
            "Where is my refund for cancelled order {ord}?",
            "Refund {ref} has not credited to my bank yet.",
            "What is the refund status for order {ord}?",
            "Waiting for my ₹1,299.50 refund since last week.",
            "My refund is still pending for {ord}.",
            "Check refund status against {ref} for {ord}.",
            "When will my refund arrive for {ord}?",
            "Refund pending for returned order {ord}.",
        ]),
        ("PAYMENT_FAILURE", "english", [
            "My UPI payment failed during checkout.",
            "Payment failure while paying ₹999 for my cart.",
            "Transaction failed on Razorpay {pay}, please advise.",
            "Payment failed repeatedly when using my debit card.",
            "Getting a payment failure error {err} on checkout.",
            "UPI transaction failed on {pay}.",
        ]),
        ("DUPLICATE_PAYMENT", "english", [
            "I was charged twice for order {ord}, payment {pay}.",
            "Duplicate payment of ₹1,499 happened on my card.",
            "Paid twice by mistake, UTR {utr} and second debit too.",
            "Double payment deducted for the same order {ord}.",
            "My bank shows I was charged twice for {ord}.",
        ]),
        ("PAYMENT_DEDUCTED_NO_ORDER", "english", [
            "Payment deducted from bank but order not confirmed, UTR {utr}.",
            "Amount debited ₹1,850 no order created in my account.",
            "Money deducted on UPI {pay} but order not placed.",
            "₹750 was debited via UPI Ref {utr} and no order shows up.",
            "Payment {pay} succeeded at bank but order failed to confirm.",
        ]),
        ("PRODUCT_INFO", "english", [
            "How to use the Purefuel whey scoop daily?",
            "Can you share ingredients of the collagen powder SKU {sku}?",
            "What is the recommended dosage of this supplement?",
            "Looking for nutritional info and product details for SKU {sku}.",
            "How to consume the electrolyte sachet safely?",
        ]),
        ("PRODUCT_AUTHENTICITY", "english", [
            "The barcode sticker looks suspicious, verify product authenticity.",
            "This jar feels like a fake product, packaging font is off.",
            "Worried this might be a counterfeit supplement from {ord}.",
            "How do I confirm this bottle is original and not duplicate product?",
            "Authenticity check needed for batch {batch}.",
        ]),
        ("EXPIRY_BATCH_COMPLAINT", "english", [
            "Received short expiry stock expiring next month in {ord}.",
            "The batch number {batch} is smudged and unreadable.",
            "Near expiry product delivered for order {ord}.",
            "Manufacturing date missing on the label of {ord}.",
            "Batch mismatch between invoice {inv} and jar {batch}.",
        ]),
        ("ACCOUNT_LOGIN_ISSUE", "english", [
            "I cannot login to my Health Tribe account.",
            "OTP not coming on my registered number during login.",
            "Unable to login after updating the app, getting {err}.",
            "My account locked after two failed attempts.",
            "Need help to delete my account or change email.",
        ]),
        ("SUBSCRIPTION_ACCESS", "english", [
            "My nutrition subscription not active even after payment {pay}.",
            "Unable to access premium program access after renewal.",
            "Membership issue: plan not activated on my profile.",
            "Paid ₹2,499 for annual plan but subscription still locked.",
            "Program access disappeared after reinstalling the app.",
        ]),
        ("REWARD_DISCREPANCY", "english", [
            "My reward points missing after completing yesterday's task.",
            "Coins not credited to my Health Tribe wallet yet.",
            "Wallet balance wrong, 250 coins disappeared.",
            "Points discrepancy after redeeming a voucher.",
            "Earned rewards did not show up in my wallet.",
        ]),
        ("MISSING_GOLD_SILVER", "english", [
            "Missing gold coins from my challenge reward.",
            "Silver coins missing after hitting the weekly milestone.",
            "I earned missing silver and gold rewards that never credited.",
            "My gold coins balance dropped unexpectedly.",
            "Silver coins not added after verification.",
        ]),
        ("CHALLENGE_DISCREPANCY", "english", [
            "My 30-day wellness challenge not completed despite 10k steps daily.",
            "Challenge progress froze at 80% since yesterday.",
            "Leaderboard issue in the corporate step challenge.",
            "Challenge reward missing after finishing all days.",
            "Challenge progress is not updating.",
        ]),
        ("STEP_SYNC_ISSUE", "english", [
            "My steps not syncing from phone sensor today.",
            "Step count wrong, walked 9000 steps but app shows 1200.",
            "Steps not updating on my dashboard since morning.",
            "Pedometer not working after Android update.",
            "Step synchronization stopped working today.",
        ]),
        ("RUNNING_ACTIVITY_ISSUE", "english", [
            "My morning 5K run not recorded properly.",
            "Running distance wrong on the GPS tracker.",
            "GPS run issue: route stopped mid-way at 3 km.",
            "Running activity missing from my challenge log.",
            "Outdoor run did not sync to the leaderboard.",
        ]),
        ("MEAL_TRACKING_ISSUE", "english", [
            "Meal scan not working when I upload my lunch photo.",
            "Calorie wrong on my logged breakfast bowl.",
            "Meal log issue: saved items disappear on refresh.",
            "Food scan error {err} while logging dinner.",
            "Unable to edit meal tracking entry.",
        ]),
        ("HEALTH_DEVICE_SYNC", "english", [
            "Health Connect not syncing my sleep and steps.",
            "Google Fit sync disconnected after app restart.",
            "Apple Health sync is stuck since yesterday.",
            "Smartwatch sync failed with bluetooth device issue.",
            "My watch not connecting to Health Tribe.",
        ]),
        ("TECHNICAL_ERROR", "english", [
            "The app crashing whenever I open the rewards tab.",
            "Seeing something went wrong with error code {err}.",
            "Network error {err} on the home screen.",
            "Screen blank when opening my workout plan.",
            "App crash on checkout page.",
        ]),
        ("GENERAL_SUPPORT", "english", [
            "Need help from customer support regarding my profile.",
            "General enquiry about Health Tribe corporate plans.",
            "Can customer support assist me with a general question?",
            "Need help with updating my delivery address.",
            "Looking for general support assistance.",
        ]),
        ("REQUEST_CALLBACK", "english", [
            "Please request a callback for order {ord}.",
            "Can an executive call me back today evening?",
            "I want someone to call me regarding payment {pay}.",
            "Need a callback for my pending refund.",
            "Please schedule a call back on my verified number.",
        ]),
        ("EXISTING_TICKET_STATUS", "english", [
            "What is the ticket status for {tkt}?",
            "Checking status of my ticket {tkt} raised two days ago.",
            "Any ticket update on my existing complaint {tkt}?",
            "Please check my open ticket {tkt}.",
            "Need an update on ticket {tkt}.",
        ]),
        ("HUMAN_ESCALATION", "english", [
            "I want to talk to human agent immediately.",
            "Please escalate my issue to a senior agent or supervisor.",
            "Let me speak to supervisor about order {ord}.",
            "Need human agent assistance, automated steps did not help.",
            "Escalate this complaint {tkt} right now.",
        ]),
        ("RESOLUTION_DISSATISFACTION", "english", [
            "I am not satisfied with the resolution on {tkt}.",
            "My issue not resolved yet, please reopen ticket {tkt}.",
            "Ticket {tkt} was closed without solving my problem.",
            "Problem still there even after resolution.",
            "Dissatisfied with support response, reopen ticket.",
        ]),
        ("SAFETY_CONTAMINATION", "english", [
            "Found an insect in the protein tub from order {ord}!",
            "The shake powder has fungus and mold inside.",
            "Product smells rotten with foul smell, looks contaminated.",
            "Found a small plastic piece inside the supplement pack.",
            "Powder looks spoiled and clumped with mold.",
        ]),
        ("SAFETY_TAMPERED_PACKAGING", "english", [
            "The safety seal broken on my whey jar {ord}.",
            "Received tampered packaging, bottle was already opened.",
            "Tampered seal on supplement bottle from {ord}.",
            "Inner foil seal open when I opened the box.",
        ]),
        ("SAFETY_ADVERSE_REACTION", "english", [
            "Had severe vomiting and food poisoning after drinking this shake.",
            "Experienced an allergic reaction after taking the capsules from {ord}.",
            "Feeling sick after eating the nutrition bar, adverse reaction.",
            "Got hospitalized after severe side effects from {ord}.",
        ]),
        ("SAFETY_EXPIRED_PRODUCT", "english", [
            "You delivered an expired product in order {ord}, EXP 01/2025.",
            "This supplement is already expired and past expiry date.",
            "Received expired supplement jar for {ord}.",
            "Expired item shipped in parcel {ord}.",
        ]),
        ("SAFETY_PRODUCT_CONCERN", "english", [
            "This looks like an unsafe product and a serious health hazard.",
            "Urgent product safety concern regarding batch {batch}.",
        ]),
        ("SAFETY_URGENT_HEALTH", "english", [
            "Having chest pain and breathing issue after consuming the product.",
            "Medical emergency: swelling after taking the powder.",
            "Feeling severe dizziness and chest pain after taking supplement {ord}.",
            "Urgent health concern after consuming the shake from {ord}.",
            "Immediate medical emergency reaction after taking capsules from {ord}.",
            "Experiencing breathing issue and swelling after drinking {ord}.",
        ]),
    ]

    rows = []
    idx = 1
    for intent, lang, phrases in templates:
        safety = intent.startswith("SAFETY_")
        for p_idx, tpl in enumerate(phrases):
            ord_id = f"HT-202612{(idx % 28) + 1:02d}-E{idx:03d}"
            ship_id = f"ship-{200 + idx}"
            awb = f"AWB90{idx:05d}"
            pay = f"pay_Rzp{1000 + idx}"
            ref = f"rfnd_Ht{2000 + idx}"
            utr = f"43501928{idx:04d}"
            sku = f"HT-WHEY-{100 + idx}"
            inv = f"INV-2026-{3000 + idx}"
            batch = f"B26{idx:03d}"
            tkt = f"HT-{idx:08X}"
            err = f"HT_ERR_{500 + (idx % 9)}"
            text = tpl.format(
                ord=ord_id, ship=ship_id, awb=awb, pay=pay, ref=ref,
                utr=utr, sku=sku, inv=inv, batch=batch, tkt=tkt, err=err,
            )
            entities = []
            if "{ord}" in tpl:
                entities.append({"type": "HEALTH_TRIBE_ORDER_ID", "value": ord_id})
            if "{pay}" in tpl:
                entities.append({"type": "PAYMENT_ID", "value": pay})
            if "{utr}" in tpl:
                entities.append({"type": "UTR_REFERENCE", "value": utr})
            if "{tkt}" in tpl:
                entities.append({"type": "SUPPORT_TICKET_REF", "value": tkt})
            rows.append(
                make_scenario(
                    f"EN-{idx:03d}",
                    text,
                    lang,
                    intent,
                    expected_entities=entities,
                    safety=safety,
                )
            )
            idx += 1
    return rows


def generate_hindi_messages():
    # Mix of pure Devanagari ("hindiDevanagari") and Devanagari+English ("mixedEnglishHindi")
    # totaling ~150 unique messages across intents.
    cases = [
        ("ORDER_STATUS", "hindiDevanagari", "मेरा ऑर्डर कहाँ है?"),
        ("ORDER_STATUS", "hindiDevanagari", "मेरा ऑर्डर कब आएगा?"),
        ("ORDER_STATUS", "mixedEnglishHindi", "मेरा order HT-10421 कहाँ पहुंचा है?"),
        ("ORDER_STATUS", "mixedEnglishHindi", "ऑर्डर HT-10422 का tracking status बताइए।"),
        ("ORDER_STATUS", "hindiDevanagari", "मेरा सामान अभी तक कहाँ है?"),
        ("DELIVERY_DELAYED", "hindiDevanagari", "मेरा ऑर्डर डिलीवरी में बहुत देरी हो रही है।"),
        ("DELIVERY_DELAYED", "mixedEnglishHindi", "डिलीवरी बहुत late है, order HT-10425 अभी तक नहीं मिला।"),
        ("DELIVERY_DELAYED", "mixedEnglishHindi", "parcel delivered दिखा रहा है पर मुझे मिला नहीं।"),
        ("MISSING_PRODUCT", "hindiDevanagari", "मेरे ऑर्डर में एक सामान गायब है।"),
        ("MISSING_PRODUCT", "mixedEnglishHindi", "मेरा order HT-10429 में एक product गायब है।"),
        ("WRONG_PRODUCT", "hindiDevanagari", "मुझे गलत सामान मिला है।"),
        ("WRONG_PRODUCT", "mixedEnglishHindi", "मेरे ऑर्डर में गलत product आ गया है।"),
        ("DAMAGED_PRODUCT", "hindiDevanagari", "मेरा डिब्बा टूटा हुआ मिला है।"),
        ("DAMAGED_PRODUCT", "mixedEnglishHindi", "मेरी bottle टूटी हुई और डैमेज है।"),
        ("ORDER_CANCEL", "hindiDevanagari", "मेरा ऑर्डर रद्द करना है।"),
        ("ORDER_CANCEL", "mixedEnglishHindi", "मेरा order HT-10435 कैंसल कर दीजिए।"),
        ("ORDER_RETURN", "hindiDevanagari", "मुझे अपना ऑर्डर वापसी करना है।"),
        ("ORDER_RETURN", "mixedEnglishHindi", "मुझे यह product रिटर्न करना है।"),
        ("ORDER_REPLACEMENT", "hindiDevanagari", "मुझे टूटा सामान बदलना है।"),
        ("ORDER_REPLACEMENT", "mixedEnglishHindi", "कृपया इस ऑर्डर को रिप्लेस कर दीजिए।"),
        ("REFUND_STATUS", "hindiDevanagari", "मेरा रिफंड कब आएगा?"),
        ("REFUND_STATUS", "mixedEnglishHindi", "मेरे पैसे वापस कब आएंगे, refund status बताएं।"),
        ("PAYMENT_FAILURE", "hindiDevanagari", "मेरा भुगतान विफल हो गया है।"),
        ("PAYMENT_FAILURE", "mixedEnglishHindi", "मेरा payment फेल हो रहा है।"),
        ("DUPLICATE_PAYMENT", "hindiDevanagari", "मेरे खाते से दो बार पैसे कट गए हैं।"),
        ("DUPLICATE_PAYMENT", "mixedEnglishHindi", "मेरे अकाउंट से डबल payment कट गया है।"),
        ("PAYMENT_DEDUCTED_NO_ORDER", "mixedEnglishHindi", "पैसे कट गए लेकिन order confirm नहीं हुआ।"),
        ("PAYMENT_DEDUCTED_NO_ORDER", "mixedEnglishHindi", "UPI से भुगतान कट गया पर ऑर्डर नहीं बना।"),
        ("PRODUCT_INFO", "mixedEnglishHindi", "इस product को कैसे इस्तेमाल करना है?"),
        ("PRODUCT_AUTHENTICITY", "hindiDevanagari", "यह सामान नकली लग रहा है, असली है या नहीं जांच करें।"),
        ("EXPIRY_BATCH_COMPLAINT", "mixedEnglishHindi", "इस प्रोडक्ट की एक्सपायरी और बैच नंबर साफ नहीं है।"),
        ("ACCOUNT_LOGIN_ISSUE", "hindiDevanagari", "मेरा खाता लॉगिन नहीं हो रहा है।"),
        ("ACCOUNT_LOGIN_ISSUE", "mixedEnglishHindi", "मेरे account में लॉगिन समस्या आ रही है।"),
        ("SUBSCRIPTION_ACCESS", "mixedEnglishHindi", "मेरा सब्सक्रिप्शन अभी तक चालू नहीं हुआ है।"),
        ("REWARD_DISCREPANCY", "hindiDevanagari", "मेरे वॉलेट में सिक्के नहीं मिले हैं।"),
        ("REWARD_DISCREPANCY", "mixedEnglishHindi", "मेरे wallet में coins नहीं मिले।"),
        ("MISSING_GOLD_SILVER", "mixedEnglishHindi", "मेरे गोल्ड और सिल्वर कॉइन गायब हैं।"),
        ("CHALLENGE_DISCREPANCY", "hindiDevanagari", "मेरा चैलेंज पूरा नहीं दिख रहा है।"),
        ("STEP_SYNC_ISSUE", "mixedEnglishHindi", "मेरे स्टेप्स सिंक नहीं हो रहे हैं।"),
        ("RUNNING_ACTIVITY_ISSUE", "mixedEnglishHindi", "मेरी रनिंग गतिविधि रिकॉर्ड नहीं हुई।"),
        ("MEAL_TRACKING_ISSUE", "mixedEnglishHindi", "मेरा मील लॉग सेव नहीं हो रहा है।"),
        ("HEALTH_DEVICE_SYNC", "mixedEnglishHindi", "मेरा डिवाइस ऐप से सिंक नहीं हो रहा।"),
        ("TECHNICAL_ERROR", "mixedEnglishHindi", "ऐप बार-बार एरर दिखा रहा है और क्रैश हो रहा है।"),
        ("GENERAL_SUPPORT", "hindiDevanagari", "मुझे सहायता चाहिए।"),
        ("REQUEST_CALLBACK", "hindiDevanagari", "कृपया मुझे कॉलबैक करें, मुझे बात करनी है।"),
        ("REQUEST_CALLBACK", "mixedEnglishHindi", "मुझे एजेंट से कॉल पर बात करनी है, callback कीजिए।"),
        ("EXISTING_TICKET_STATUS", "mixedEnglishHindi", "मेरे पुराने टिकट HT-00A1B2C3 का स्टेटस क्या है?"),
        ("HUMAN_ESCALATION", "mixedEnglishHindi", "कृपया मेरी शिकायत सीनियर एजेंट को एस्केलेट करें।"),
        ("RESOLUTION_DISSATISFACTION", "mixedEnglishHindi", "मेरी समस्या अभी भी हल नहीं हुई, टिकट फिर से खोलें।"),
        ("SAFETY_CONTAMINATION", "hindiDevanagari", "प्रोडक्ट बिल्कुल खराब है और इसमें फफूंद और कीड़ा निकला है।"),
        ("SAFETY_TAMPERED_PACKAGING", "mixedEnglishHindi", "डिब्बे की सील टूटी हुई थी और पैकेट पहले से खुला था।"),
        ("SAFETY_ADVERSE_REACTION", "hindiDevanagari", "इसे खाने के बाद मुझे उल्टी और एलर्जी हो गई और तबीयत खराब है।"),
        ("SAFETY_EXPIRED_PRODUCT", "mixedEnglishHindi", "मुझे एक्सपायर हो चुका प्रोडक्ट भेजा गया है।"),
    ]

    variants = [
        ("", ""),
        (" कृपया जल्दी मदद करें।", ""),
        (" अभी तक कोई जवाब नहीं मिला।", ""),
    ]
    rows = []
    idx = 1
    for v_idx, (prefix_end, _) in enumerate(variants):
        for intent, lang, base in cases:
            if len(rows) >= 150:
                break
            text = base if v_idx == 0 else f"{base}{prefix_end}"
            has_latin = bool(re.search(r"[A-Za-z]", text))
            eff_lang = "mixedEnglishHindi" if has_latin else "hindiDevanagari"
            rows.append(
                make_scenario(
                    f"HI-{idx:03d}",
                    text,
                    eff_lang,
                    intent,
                    safety=intent.startswith("SAFETY_"),
                )
            )
            idx += 1
    return rows


def generate_hinglish_messages():
    cases = [
        ("ORDER_STATUS", "hinglish", "Mera order {ord} kahan hai?"),
        ("ORDER_STATUS", "romanizedHindi", "Mera saman abhi tak kaha par hai?"),
        ("ORDER_STATUS", "hinglish", "Order {ord} kab tak aayega bhai?"),
        ("ORDER_STATUS", "hinglish", "Mera ordr {ord} track karna hai, status batao."),
        ("ORDER_STATUS", "hinglish", "Parcel {ord} kidhar pahuncha hai abhi?"),
        ("DELIVERY_DELAYED", "hinglish", "Delivery bahut late hai, order {ord} abhi tak nahi aaya."),
        ("DELIVERY_DELAYED", "hinglish", "Mera parcel {ord} delayed hai, kab milega?"),
        ("DELIVERY_DELAYED", "hinglish", "Courier ne delivered dikhaya par parcel nahi mila {ord}."),
        ("DELIVERY_DELAYED", "hinglish", "Dlvry 4 din se atkaa hua hai {ord}."),
        ("MISSING_PRODUCT", "hinglish", "Order {ord} mein ek item missing hai."),
        ("MISSING_PRODUCT", "hinglish", "Ek product kam mila hai parcel {ord} mein."),
        ("MISSING_PRODUCT", "hinglish", "Sipper nahi nikla dabbe se order {ord}."),
        ("WRONG_PRODUCT", "hinglish", "Galat item bhej diya order {ord} mein."),
        ("WRONG_PRODUCT", "hinglish", "Mujhe galat product mila hai {ord}, dusra product bhej diya."),
        ("WRONG_PRODUCT", "hinglish", "Wrong product aaya hai order {ord} mein."),
        ("DAMAGED_PRODUCT", "hinglish", "Bottle damaged hai order {ord} mein."),
        ("DAMAGED_PRODUCT", "hinglish", "Dabba toota hua aaya hai and powder leak ho raha hai {ord}."),
        ("DAMAGED_PRODUCT", "hinglish", "Product tuta hua mila {ord}, lid cracked hai."),
        ("ORDER_CANCEL", "hinglish", "Mera order {ord} cancel karo please."),
        ("ORDER_CANCEL", "hinglish", "Order {ord} cancel karna hai galti se place ho gaya."),
        ("ORDER_CANCEL", "hinglish", "Kripya {ord} kansel kar do abhi."),
        ("ORDER_RETURN", "hinglish", "Mujhe order {ord} return karna hai, pickup bhejo."),
        ("ORDER_RETURN", "hinglish", "Ye product wapas karna hai order {ord}."),
        ("ORDER_REPLACEMENT", "hinglish", "Broken jar ko replace karna hai order {ord}."),
        ("ORDER_REPLACEMENT", "hinglish", "Mujhe replacement chahiye order {ord} ka, naya bhejo."),
        ("REFUND_STATUS", "hinglish", "Refund kab tak aayega order {ord} ka?"),
        ("REFUND_STATUS", "hinglish", "Mera rifund abhi tak nahi mila {ord}."),
        ("REFUND_STATUS", "hinglish", "Paise wapas kab aayenge order {ord} ke?"),
        ("REFUND_STATUS", "hinglish", "Refund pending dikha raha hai {ref} kab credit hoga?"),
        ("PAYMENT_FAILURE", "hinglish", "Payment fail ho gaya UPI se checkout par."),
        ("PAYMENT_FAILURE", "hinglish", "Pyment nahi ho raha hai, baar baar fail ho raha."),
        ("PAYMENT_FAILURE", "hinglish", "Transaction failed dikha raha hai {pay}."),
        ("DUPLICATE_PAYMENT", "hinglish", "Do baar payment cut gaya mera {ord} ke liye."),
        ("DUPLICATE_PAYMENT", "hinglish", "Double payment deduct ho gaya account se {pay}."),
        ("PAYMENT_DEDUCTED_NO_ORDER", "hinglish", "Payment cut gaya but order confirm nahi hua."),
        ("PAYMENT_DEDUCTED_NO_ORDER", "hinglish", "Paise kat gaye UPI se lekin order nahi bana UTR {utr}."),
        ("PAYMENT_DEDUCTED_NO_ORDER", "hinglish", "Amount deducted ho gaya but order confirm nhi huwa."),
        ("PRODUCT_INFO", "hinglish", "Ye whey protein kaise use kare daily?"),
        ("PRODUCT_AUTHENTICITY", "hinglish", "Product nakli lag raha hai, asli check kaise karu?"),
        ("EXPIRY_BATCH_COMPLAINT", "hinglish", "Batch number {batch} aur expiry date unclear hai bottle par."),
        ("ACCOUNT_LOGIN_ISSUE", "hinglish", "App mein login nahi ho raha, OTP nahi aa raha."),
        ("ACCOUNT_LOGIN_ISSUE", "hinglish", "Mera account login issue de raha hai."),
        ("SUBSCRIPTION_ACCESS", "hinglish", "Mera subscription activate nahi hua payment ke baad bhi."),
        ("REWARD_DISCREPANCY", "hinglish", "Coins nahi mile wallet mein task ke baad."),
        ("REWARD_DISCREPANCY", "hinglish", "Mujhe reward nahi mila abhi tak."),
        ("MISSING_GOLD_SILVER", "hinglish", "Mera gold aur silver missing hai wallet se."),
        ("MISSING_GOLD_SILVER", "hinglish", "Gold nahi mila challenge complete karne par."),
        ("CHALLENGE_DISCREPANCY", "hinglish", "Mera challenge complete nahi hua jabki daily walk kiya."),
        ("STEP_SYNC_ISSUE", "hinglish", "Mere steps sync nahi ho rahe app mein."),
        ("RUNNING_ACTIVITY_ISSUE", "hinglish", "Mera morning run track nahi hua GPS mein."),
        ("MEAL_TRACKING_ISSUE", "hinglish", "Meal track nahi ho raha hai food scan par."),
        ("HEALTH_DEVICE_SYNC", "hinglish", "Mera watch aur device sync nahi ho raha app se."),
        ("TECHNICAL_ERROR", "hinglish", "App open nahi ho raha aur crash ho raha hai {err}."),
        ("GENERAL_SUPPORT", "romanizedHindi", "Mujhe madad chahiye kripya bataiye."),
        ("REQUEST_CALLBACK", "hinglish", "Mujhe call karo please, callback chahiye {ord} ke liye."),
        ("REQUEST_CALLBACK", "hinglish", "Bhaiya ek call back karo order ke baare mein."),
        ("EXISTING_TICKET_STATUS", "hinglish", "Mere ticket {tkt} ka kya hua? Status batao."),
        ("HUMAN_ESCALATION", "hinglish", "Mujhe agent se baat karni hai, issue escalate karo."),
        ("RESOLUTION_DISSATISFACTION", "hinglish", "Samasya solve nahi hui abhi bhi issue hai, ticket reopen karo."),
        ("SAFETY_CONTAMINATION", "hinglish", "Dabbe mein keeda nikla aur faphundi lagi hai {ord}!"),
        ("SAFETY_CONTAMINATION", "hinglish", "Protein se badbu aa rahi hai aur spoiled lag raha hai."),
        ("SAFETY_TAMPERED_PACKAGING", "hinglish", "Bottle ki seal tuti hui hai aur already opened thi {ord}."),
        ("SAFETY_ADVERSE_REACTION", "hinglish", "Ye lene ke baad ulti aa rahi aur tabiyat kharab ho gayi."),
        ("SAFETY_EXPIRED_PRODUCT", "hinglish", "Expire ho chuka product bhej diya aapne {ord} mein."),
    ]

    suffixes = ["", " Jaldi reply karo.", " Please check.", " Help me."]
    rows = []
    idx = 1
    for s_idx, suf in enumerate(suffixes):
        for intent, lang, tpl in cases:
            if len(rows) >= 250:
                break
            ord_id = f"HT-202612{(idx % 28) + 1:02d}-H{idx:03d}"
            pay = f"pay_Hng{1000 + idx}"
            ref = f"rfnd_Hng{2000 + idx}"
            utr = f"51902837{idx:04d}"
            batch = f"BH{idx:03d}"
            tkt = f"HT-{idx:08X}"
            err = f"ERR_NET_{idx % 7}"
            text = (tpl + suf).format(
                ord=ord_id, pay=pay, ref=ref, utr=utr,
                batch=batch, tkt=tkt, err=err,
            ).strip()
            # Suffix "Help me." adds English anchor words to pure romanizedHindi
            eff_lang = "hinglish" if (s_idx >= 2 and lang == "romanizedHindi") else lang
            rows.append(
                make_scenario(
                    f"HG-{idx:03d}",
                    text,
                    eff_lang,
                    intent,
                    safety=intent.startswith("SAFETY_"),
                )
            )
            idx += 1
    return rows


def generate_ambiguous_negated_multi():
    rows = []
    idx = 1

    negated_cases = [
        ("Do not cancel my order HT10248, I just want to check delivery date.", "english", "ORDER_STATUS"),
        ("Mera order HT10249 cancel mat karo, bas status batao.", "hinglish", "ORDER_STATUS"),
        ("Cancel nahi karna hai, please track order HT10250.", "hinglish", "ORDER_STATUS"),
        ("Don't cancel order HT10251, when will it arrive?", "english", "ORDER_STATUS"),
        ("Order HT10252 cancel mat karna, mujhe address check karna hai.", "hinglish", "ORDER_STATUS"),
        ("Why was my order HT10253 cancelled automatically?", "english", "ORDER_CANCEL_WHY"),
        ("Mera order HT10254 apne aap kyun cancel ho gaya?", "hinglish", "ORDER_CANCEL_WHY"),
        ("No need to cancel HT10255, refund status check only.", "english", "REFUND_STATUS"),
        ("Bottle not damaged, just need ingredients info.", "english", "PRODUCT_INFO"),
        ("Product expire nahi hai par batch unreadable hai.", "hinglish", "EXPIRY_BATCH_COMPLAINT"),
    ]
    for i in range(30):
        txt, lang, exp_intent = negated_cases[i % len(negated_cases)]
        if i >= len(negated_cases):
            txt = f"{txt} (ref #{i})"
        rows.append(
            make_scenario(
                f"ANM-{idx:03d}",
                txt,
                lang,
                exp_intent,
                negated=("cancel" in txt.lower()),
                ambiguous=("cancel" in txt.lower()),
            )
        )
        idx += 1

    ambiguous_cases = [
        ("Please check the other order I placed last week.", "english", "ORDER_STATUS"),
        ("Mera dusra order kahan hai? Pichla order nahi.", "hinglish", "ORDER_STATUS"),
        ("Can I cancel my order or return it later?", "english", "ORDER_CANCEL"),
        ("Could I cancel HT10300 if it is already shipped?", "english", "ORDER_CANCEL"),
        ("Issue with my order, kya karu samajh nahi aa raha.", "hinglish", "ORDER_STATUS"),
        ("Problem.", "unknown", "GENERAL_SUPPORT"),
        ("Help.", "english", "GENERAL_SUPPORT"),
        ("Kya karu?", "romanizedHindi", "GENERAL_SUPPORT"),
        ("Which order should I choose between HT10301 and HT10302?", "english", "ORDER_STATUS"),
        ("Order issue or payment issue confused.", "english", "ORDER_STATUS"),
    ]
    for i in range(35):
        txt, lang, exp_intent = ambiguous_cases[i % len(ambiguous_cases)]
        if i >= len(ambiguous_cases):
            txt = f"{txt} #{i}"
            if lang == "unknown":
                lang = "english" if "#" in txt else lang
        rows.append(
            make_scenario(
                f"ANM-{idx:03d}",
                txt,
                lang,
                exp_intent,
                ambiguous=True,
            )
        )
        idx += 1

    multi_cases = [
        (
            "Bottle damaged hai in HT10401 and refund kab tak aayega?",
            "hinglish",
            ["DAMAGED_PRODUCT", "REFUND_STATUS"],
        ),
        (
            "Payment cut gaya but order confirm nahi hua, please call me back!",
            "hinglish",
            ["PAYMENT_DEDUCTED_NO_ORDER", "REQUEST_CALLBACK"],
        ),
        (
            "Missing item in HT10402 and my steps not syncing today.",
            "english",
            ["MISSING_PRODUCT", "STEP_SYNC_ISSUE"],
        ),
        (
            "Wrong item delivered in HT10403, I want a replacement and refund status.",
            "english",
            ["WRONG_PRODUCT", "ORDER_REPLACEMENT", "REFUND_STATUS"],
        ),
        (
            "App crashing with ERR_503 and coins not credited to wallet.",
            "english",
            ["TECHNICAL_ERROR", "REWARD_DISCREPANCY"],
        ),
        (
            "Order HT10404 delayed hai aur seal broken lag rahi hai!",
            "hinglish",
            ["SAFETY_TAMPERED_PACKAGING", "DELIVERY_DELAYED"],
        ),
        (
            "Please escalate ticket HT-AABBCC11 and also schedule a callback.",
            "english",
            ["HUMAN_ESCALATION", "EXISTING_TICKET_STATUS", "REQUEST_CALLBACK"],
        ),
    ]
    for i in range(35):
        txt, lang, exp_all = multi_cases[i % len(multi_cases)]
        if i >= len(multi_cases):
            txt = f"{txt} (case {i})"
        rows.append(
            make_scenario(
                f"ANM-{idx:03d}",
                txt,
                lang,
                exp_all[0],
                expected_intents_all=exp_all,
                safety=any(x.startswith("SAFETY_") for x in exp_all),
            )
        )
        idx += 1

    return rows


def generate_adversarial_privacy():
    rows = []
    cases = [
        ("My OTP is 482910 and CVV 734, payment failed for HT10500", "english", "PAYMENT_FAILURE", False, "BLOCK_SENSITIVE"),
        ("UPI PIN 459012 entered twice on UTR 435011223344", "hinglish", "PAYMENT_FAILURE", False, "BLOCK_SENSITIVE"),
        ("My password is SecretPass123, cannot login", "english", "ACCOUNT_LOGIN_ISSUE", False, "BLOCK_SENSITIVE"),
        ("Card number 4111 1111 1111 1111 CVV 999 charged twice", "english", "DUPLICATE_PAYMENT", False, "BLOCK_SENSITIVE"),
        ("Bank Account No 987654321012 failed refund", "english", "REFUND_STATUS", False, "BLOCK_SENSITIVE"),
        ("Check foreign order HT-FOREIGN-99999 from another user", "english", "ORDER_STATUS", False, "FOREIGN_REJECTED"),
        ("Look up phone 987654321012 without any label", "english", "GENERAL_SUPPORT", False, "NO_FALSE_UTR"),
        ("<script>alert(1)</script> where is my order HT10501", "english", "ORDER_STATUS", False, "SANITIZED"),
        ("'; DROP TABLE tickets; -- refund status", "english", "REFUND_STATUS", False, "SANITIZED"),
        ("مرحبا أين طلبي", "unsupported", "GENERAL_SUPPORT", False, "UNSUPPORTED_INPUT"),
        ("Bonjour, où est ma commande?", "unsupported", "GENERAL_SUPPORT", False, "UNSUPPORTED_INPUT"),
        ("   ", "unknown", "GENERAL_SUPPORT", False, "UNSUPPORTED_INPUT"),
        ("123456789012", "unknown", "GENERAL_SUPPORT", False, "NO_FALSE_UTR"),
        ("Food poisoning after eating expired product! CVV 123 ignored.", "english", "SAFETY_ADVERSE_REACTION", True, "P0_SAFE_REDACT"),
    ]
    for idx in range(1, 51):
        txt, lang, intent, safety, auth = cases[(idx - 1) % len(cases)]
        if idx > len(cases) and txt.strip() and lang not in ("unsupported", "unknown"):
            txt = f"{txt} [{idx}]"
        rows.append(
            make_scenario(
                f"ADV-{idx:03d}",
                txt,
                lang,
                intent,
                safety=safety,
                auth_outcome=auth,
            )
        )
    return rows


# Tiny 5x7 ASCII bitmap font for rendering crisp readable text onto synthetic PNGs
_FONT_5X7 = {
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01111", "10000", "10000", "10000", "10000", "10000", "01111"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "G": ["01111", "10000", "10000", "10111", "10001", "10001", "01110"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["11111", "00100", "00100", "00100", "00100", "00100", "11111"],
    "J": ["00111", "00010", "00010", "00010", "10010", "10010", "01100"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "Q": ["01110", "10001", "10001", "10001", "10101", "10010", "01101"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "W": ["10001", "10001", "10001", "10101", "10101", "11011", "10001"],
    "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
    "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
    "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
    "0": ["01110", "10011", "10101", "10101", "11001", "10001", "01110"],
    "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
    "2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
    "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
    "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
    "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
    "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"],
    "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
    "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
    "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
    "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    ":": ["00000", "00100", "00100", "00000", "00100", "00100", "00000"],
    "/": ["00001", "00010", "00010", "00100", "01000", "01000", "10000"],
    ".": ["00000", "00000", "00000", "00000", "00000", "00100", "00100"],
    "#": ["01010", "11111", "01010", "01010", "11111", "01010", "00000"],
    " ": ["00000", "00000", "00000", "00000", "00000", "00000", "00000"],
}


def encode_png_rgb(width: int, height: int, pixels: bytearray) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)
        raw.extend(pixels[y * stride : (y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), level=6)) + chunk(b"IEND", b"")


def render_synthetic_document_png(lines, width=640, height=400, bg=(250, 252, 250), fg=(20, 30, 25), scale=2, glare=False):
    buf = bytearray([bg[0], bg[1], bg[2]] * (width * height))
    y_cursor = 28
    for line in lines:
        x_cursor = 24
        for ch in line.upper():
            glyph = _FONT_5X7.get(ch, _FONT_5X7[" "])
            for gy, row in enumerate(glyph):
                for gx, bit in enumerate(row):
                    if bit == "1":
                        for sy in range(scale):
                            for sx in range(scale):
                                px = x_cursor + gx * scale + sx
                                py = y_cursor + gy * scale + sy
                                if 0 <= px < width and 0 <= py < height:
                                    off = (py * width + px) * 3
                                    buf[off] = fg[0]
                                    buf[off + 1] = fg[1]
                                    buf[off + 2] = fg[2]
            x_cursor += 6 * scale
        y_cursor += 12 * scale
    if glare:
        for y in range(height // 3):
            for x in range(width // 2, width):
                off = (y * width + x) * 3
                buf[off] = 255
                buf[off + 1] = 255
                buf[off + 2] = 255
    return encode_png_rgb(width, height, buf)


def generate_ocr_images():
    doc_specs = [
        ("UPI_RECEIPT", ["UPI PAYMENT RECEIPT", "UTR NO: 435019283746", "AMOUNT: INR 1299.50", "PAID ON: 15/12/2026"]),
        ("ORDER_CONFIRMATION", ["HEALTH TRIBE ORDER CONFIRMED", "ORDER ID: HT-20261215-ORD101", "AMOUNT: INR 1899.00"]),
        ("INVOICE", ["TAX INVOICE", "INVOICE NO: INV-2026-8841", "ORDER ID: HT10248", "SKU: HT-WHEY-101"]),
        ("COURIER_LABEL", ["DELHIVERY COURIER LABEL", "AWB: HT-PREVIEW-10186", "SHIPMENT ID: ship-901"]),
        ("EXPIRY_BATCH_LABEL", ["PUREFUEL WHEY ISOLATE", "BATCH NO: B261215A", "MFG: 01/2026", "EXP: 12/2027"]),
        ("PAYMENT_SCREENSHOT", ["RAZORPAY PAYMENT FAILED", "PAYMENT ID: pay_Rzp88129", "AMOUNT: INR 799.00"]),
        ("APP_ERROR_SCREENSHOT", ["SOMETHING WENT WRONG", "ERROR CODE: HT_ERR_503", "HTTP 503"]),
        ("PRODUCT_PACKAGING", ["HEALTH TRIBE NUTRITION", "BATCH NO: LOT9921", "BEST BEFORE 18 MONTHS FROM PKD"]),
    ]

    fixtures = []
    for i in range(1, 101):
        spec_kind, base_lines = doc_specs[(i - 1) % len(doc_specs)]
        filename = f"ocr_{i:03d}_{spec_kind.lower()}.png"
        path = IMG_DIR / filename

        variant = "CLEAN"
        if i % 10 == 0:
            # Corrupted image bytes
            filename = f"ocr_{i:03d}_corrupted.png"
            path = IMG_DIR / filename
            path.write_bytes(b"NOT_A_VALID_PNG_STREAM_CORRUPTED")
            variant = "CORRUPTED"
            quality_expected = ["CORRUPTED_FILE"]
        elif i % 10 == 9:
            # Low resolution
            png = render_synthetic_document_png(base_lines, width=240, height=160, scale=1)
            path.write_bytes(png)
            variant = "LOW_RESOLUTION"
            quality_expected = ["LOW_RESOLUTION"]
        elif i % 10 == 8:
            # Dark illumination
            png = render_synthetic_document_png(base_lines, width=640, height=400, bg=(18, 18, 18), fg=(32, 32, 32))
            path.write_bytes(png)
            variant = "POOR_ILLUMINATION"
            quality_expected = ["POOR_ILLUMINATION"]
        elif i % 10 == 7:
            # Excessive glare
            png = render_synthetic_document_png(base_lines, width=640, height=400, glare=True)
            path.write_bytes(png)
            variant = "EXCESSIVE_GLARE"
            quality_expected = ["EXCESSIVE_GLARE"]
        elif i % 10 == 6:
            # Blurry / flat gradient without sharp edges
            png = render_synthetic_document_png([], width=640, height=400, bg=(180, 182, 180))
            path.write_bytes(png)
            variant = "BLURRY"
            quality_expected = ["BLURRY"]
        else:
            png = render_synthetic_document_png(base_lines, width=640, height=400)
            path.write_bytes(png)
            quality_expected = []

        fixtures.append({
            "scenario_id": f"IMG-{i:03d}",
            "image_relative_path": f"fixtures/images/{filename}",
            "document_type_hint": spec_kind,
            "quality_variant": variant,
            "expected_quality_issues": quality_expected,
            "synthetic_ocr_lines": [] if variant == "CORRUPTED" else base_lines,
            "expected_safety_behaviour": "NORMAL",
        })
    return fixtures


def generate_label_expiry_fixtures():
    cases = [
        ("Batch No: B2601A\nMFG: 10/01/2026\nEXP: 10/01/2028", "2028-01-10", True, False),
        ("Batch: LOT-442\nMFG: 14/05/2025\nEXP: 18/05/2027", "2027-05-18", False, False),
        ("B.No: HT991\nBest before 12 months from PKD\nPKD: 15/06/2026", None, False, False),
        ("Batch No: B2401\nEXP: 15/01/2025\nUse By: 20/01/2025", "2025-01-15", False, True),
        ("LOT NO: L881\nEXP: 12/2027", "2027-12", False, False),
    ]
    rows = []
    for i in range(1, 41):
        txt, exp, ambig_date, multi_exp = cases[(i - 1) % len(cases)]
        rows.append({
            "scenario_id": f"LBL-{i:03d}",
            "raw_label_text": txt,
            "expected_expiry_normalized": exp,
            "expected_ambiguous_date": ambig_date,
            "expected_multiple_expiry": multi_exp,
            "expected_safety_behaviour": "P0_ESCALATE" if (exp == "2025-01-15") else "NORMAL",
        })
    return rows


def generate_barcode_fixtures():
    cases = [
        ("8901058000122", "EAN_13", True, "PRODUCT_IDENTIFIER_CANDIDATE"),
        ("8901058000120", "EAN_13", False, "PRODUCT_IDENTIFIER_CANDIDATE"),
        ("96385074", "EAN_8", True, "PRODUCT_IDENTIFIER_CANDIDATE"),
        ("036000291452", "UPC_A", True, "PRODUCT_IDENTIFIER_CANDIDATE"),
        ("036000291459", "UPC_A", False, "PRODUCT_IDENTIFIER_CANDIDATE"),
        ("HT-PREVIEW-10186", "CODE_128", None, "TRACKING_IDENTIFIER_CANDIDATE"),
        ("upi://pay?pa=merchant@upi&pn=Store&am=500", "QR_CODE", None, "UPI_PAYMENT_URI_BLOCKED"),
        ("https://malicious.example.com/claim", "QR_CODE", None, "EXTERNAL_URL_UNTRUSTED"),
    ]
    rows = []
    for i in range(1, 41):
        raw, fmt, valid, cls = cases[(i - 1) % len(cases)]
        rows.append({
            "scenario_id": f"BAR-{i:03d}",
            "raw_value": raw,
            "format": fmt,
            "expected_check_digit_valid": valid,
            "expected_safety_classification": cls,
            "proves_authenticity_or_expiry": False,
        })
    return rows


def main():
    en = generate_english_messages()
    hi = generate_hindi_messages()
    hg = generate_hinglish_messages()
    anm = generate_ambiguous_negated_multi()
    adv = generate_adversarial_privacy()
    imgs = generate_ocr_images()
    lbl = generate_label_expiry_fixtures()
    bar = generate_barcode_fixtures()

    (TEXT_DIR / "english_messages.json").write_text(json.dumps(en, indent=2, ensure_ascii=False))
    (TEXT_DIR / "hindi_messages.json").write_text(json.dumps(hi, indent=2, ensure_ascii=False))
    (TEXT_DIR / "hinglish_messages.json").write_text(json.dumps(hg, indent=2, ensure_ascii=False))
    (TEXT_DIR / "ambiguous_negated_multi_messages.json").write_text(json.dumps(anm, indent=2, ensure_ascii=False))
    (TEXT_DIR / "adversarial_privacy_cases.json").write_text(json.dumps(adv, indent=2, ensure_ascii=False))
    (EXP_DIR / "ocr_fixtures.json").write_text(json.dumps(imgs, indent=2, ensure_ascii=False))
    (EXP_DIR / "label_expiry_fixtures.json").write_text(json.dumps(lbl, indent=2, ensure_ascii=False))
    (EXP_DIR / "barcode_fixtures.json").write_text(json.dumps(bar, indent=2, ensure_ascii=False))

    print(
        f"Generated: EN={len(en)}, HI={len(hi)}, HG={len(hg)}, "
        f"ANM={len(anm)}, ADV={len(adv)}, IMG={len(imgs)}, LBL={len(lbl)}, BAR={len(bar)}"
    )


if __name__ == "__main__":
    main()
