## In-App Purchase manager for Sandali Pro (One-Time Non-Consumable Unlock).
##
## Free tier:
##   - Default Dark background + Default Sand theme (index 0)
##   - All timer duration presets (1m, 3m, 5m, 15m, 30m, Custom)
##   - Flip & Reset
##
## Sandali Pro (`com.jorgekean.sandali.pro`):
##   - All 4 Sand & Glass themes
##   - 4 Photorealistic Scenic Backgrounds (Grass, Mountain, Beach, Rain)
##   - Live See-Through Camera Passthrough & Lens Switcher
##   - Motion Lock
##
## Pricing:
##   - Philippines (PH): ₱79
##   - Other countries/regions: $2.47 USD (overridden by StoreKit 2 / Google Play localized price at runtime)
extends Node

signal entitlement_changed(is_pro: bool)
signal price_updated(price_text: String)
signal purchase_status(message: String, is_error: bool)

const StateStore := preload("res://scripts/state_store.gd")
const PRODUCT_ID := "com.jorgekean.sandali.pro"

# GodotStoreKit (StoreKit 2) status codes
const SK_OK := 0
const SK_PENDING := 2
const SK_CANCELLED := 3

var state_path: String = StateStore.DEFAULT_PATH
var persistence_enabled: bool = true

var _is_pro := false
var _localized_price := ""
var _storekit2: Object = null
var _ios_store_legacy: Object = null
var _android_billing: Object = null
var _busy := false


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		persistence_enabled = false
	# Leave price empty until StoreKit / Google Play returns the user's exact storefront price
	# so we never flash a mismatched currency (e.g. USD for a Philippines Apple ID).
	_localized_price = ""
	if persistence_enabled:
		var data := StateStore.load_state(state_path)
		_is_pro = bool(data.get("pro_unlocked", false))
	if DisplayServer.get_name() != "headless":
		_init_native_store()


func _process(_delta: float) -> void:
	if _ios_store_legacy != null:
		_poll_legacy_ios_store()


# --- Public API --------------------------------------------------------------

func is_pro_unlocked() -> bool:
	return _is_pro


func is_busy() -> bool:
	return _busy


func display_price() -> String:
	return _localized_price


static func fallback_price_for_locale(locale: String) -> String:
	var upper := locale.to_upper().replace("-", "_")
	if upper.ends_with("_PH") or upper == "PH" or upper == "FIL" or upper == "TL":
		return "₱79"
	return "$2.47"


func purchase_pro() -> void:
	if _is_pro or _busy:
		return
	if _storekit2 != null:
		_busy = true
		purchase_status.emit("Connecting to App Store...", false)
		_storekit2.call("purchase", PRODUCT_ID, [])
		return
	if _ios_store_legacy != null:
		_busy = true
		purchase_status.emit("Connecting to App Store...", false)
		var res: int = _ios_store_legacy.purchase({"product_id": PRODUCT_ID})
		if res != OK:
			_busy = false
			purchase_status.emit("Could not start purchase.", true)
		return
	if _android_billing != null:
		_busy = true
		purchase_status.emit("Connecting to Google Play...", false)
		_android_billing.purchase(PRODUCT_ID)
		return

	# Debug / local preview fallback when no store backend is active.
	if OS.is_debug_build():
		_grant_pro("Unlocked Sandali Pro (Debug Sandbox)")
	else:
		purchase_status.emit("Store unavailable on this device.", true)


func restore_purchases() -> void:
	if _busy:
		return
	if _storekit2 != null:
		_busy = true
		purchase_status.emit("Restoring purchases...", false)
		_storekit2.call("restorePurchases")
		return
	if _ios_store_legacy != null:
		_busy = true
		purchase_status.emit("Restoring purchases...", false)
		_ios_store_legacy.restore_purchases()
		return
	if _android_billing != null:
		_busy = true
		purchase_status.emit("Restoring purchases...", false)
		_android_billing.queryPurchases("inapp")
		return

	if persistence_enabled:
		var data := StateStore.load_state(state_path)
		if bool(data.get("pro_unlocked", false)):
			_grant_pro("Sandali Pro restored!")
			return
	purchase_status.emit("No previous purchases found.", false)


func set_pro_unlocked_for_test(unlocked: bool) -> void:
	_is_pro = unlocked
	if persistence_enabled:
		StateStore.save_state({"pro_unlocked": _is_pro}, state_path)
	entitlement_changed.emit(_is_pro)


# --- Native StoreKit 2 (GodotStoreKit) & Fallbacks ---------------------------

func _init_native_store() -> void:
	if Engine.has_singleton("GodotStoreKit"):
		_storekit2 = Engine.get_singleton("GodotStoreKit")
	elif ClassDB.class_exists("GodotStoreKit") and ClassDB.can_instantiate("GodotStoreKit"):
		_storekit2 = ClassDB.instantiate("GodotStoreKit")

	if _storekit2 != null:
		_storekit2.connect("get_products_complete", _on_sk2_products)
		_storekit2.connect("purchased_transactions", _on_sk2_purchased_transactions)
		_storekit2.connect("revoked_transactions", _on_sk2_revoked_transactions)
		_storekit2.connect("purchase_complete", _on_sk2_purchase_complete)
		_storekit2.connect("restore_purchases_complete", _on_sk2_restore_complete)
		_storekit2.call("initialize", [PRODUCT_ID])
		_storekit2.call("getProducts", [PRODUCT_ID])
	elif Engine.has_singleton("InAppStore"):
		_ios_store_legacy = Engine.get_singleton("InAppStore")
		_ios_store_legacy.set_auto_finish_transaction(true)
		_ios_store_legacy.request_product_info({"product_ids": [PRODUCT_ID]})
	elif Engine.has_singleton("GodotGooglePlayBilling"):
		_android_billing = Engine.get_singleton("GodotGooglePlayBilling")
		if _android_billing.has_signal("connected"):
			_android_billing.connect("connected", _on_android_connected)
		if _android_billing.has_signal("sku_details_query_completed"):
			_android_billing.connect("sku_details_query_completed", _on_android_sku_details)
		if _android_billing.has_signal("purchases_updated"):
			_android_billing.connect("purchases_updated", _on_android_purchases)
		if _android_billing.has_signal("query_purchases_response"):
			_android_billing.connect("query_purchases_response", _on_android_query_response)
		_android_billing.startConnection()


func _on_sk2_products(status: int, all_products: Array) -> void:
	if status != SK_OK:
		return
	for p in all_products:
		if p is Dictionary and str(p.get("id", "")) == PRODUCT_ID:
			var dp: String = str(p.get("displayPrice", ""))
			if not dp.is_empty():
				_localized_price = dp
				price_updated.emit(_localized_price)


func _on_sk2_purchased_transactions(transactions: Array) -> void:
	for t in transactions:
		if t is Dictionary and str(t.get("productId", "")) == PRODUCT_ID:
			_grant_pro("Thank you! Sandali Pro unlocked.")
			return


func _on_sk2_revoked_transactions(transactions: Array) -> void:
	for t in transactions:
		if t is Dictionary and str(t.get("productId", "")) == PRODUCT_ID:
			_is_pro = false
			if persistence_enabled:
				StateStore.save_state({"pro_unlocked": false}, state_path)
			entitlement_changed.emit(false)
			return


func _on_sk2_purchase_complete(status: int) -> void:
	_busy = false
	match status:
		SK_OK:
			_grant_pro("Thank you! Sandali Pro unlocked.")
		SK_PENDING:
			purchase_status.emit("Purchase pending approval.", false)
		SK_CANCELLED:
			purchase_status.emit("Purchase cancelled.", false)
		_:
			purchase_status.emit("Purchase could not be completed.", true)


func _on_sk2_restore_complete(status: int) -> void:
	_busy = false
	if status == SK_OK and not _is_pro:
		purchase_status.emit("No previous purchases found.", false)
	elif status != SK_OK:
		purchase_status.emit("Could not restore purchases.", true)


func _poll_legacy_ios_store() -> void:
	while _ios_store_legacy.get_pending_event_count() > 0:
		var ev: Dictionary = _ios_store_legacy.pop_pending_event()
		var ev_type: String = str(ev.get("type", ""))
		var ev_result: String = str(ev.get("result", ""))
		match ev_type:
			"product_info":
				if ev_result == "ok":
					var prices: Array = ev.get("localized_prices", [])
					if not prices.is_empty():
						_localized_price = str(prices[0])
						price_updated.emit(_localized_price)
			"purchase":
				_busy = false
				if ev_result == "ok" and str(ev.get("product_id", "")) == PRODUCT_ID:
					_grant_pro("Thank you! Sandali Pro unlocked.")
				elif ev_result == "error":
					purchase_status.emit(str(ev.get("error", "Purchase cancelled.")), true)
			"restore":
				_busy = false
				if ev_result == "ok" and str(ev.get("product_id", "")) == PRODUCT_ID:
					_grant_pro("Sandali Pro restored!")
				elif ev_result == "completed" and not _is_pro:
					purchase_status.emit("No previous purchases found.", false)
				elif ev_result == "error":
					purchase_status.emit("Could not restore purchases.", true)


func _on_android_connected() -> void:
	_android_billing.querySkuDetails([PRODUCT_ID], "inapp")
	_android_billing.queryPurchases("inapp")


func _on_android_sku_details(skus: Array) -> void:
	for sku in skus:
		if str(sku.get("sku", "")) == PRODUCT_ID:
			_localized_price = str(sku.get("price", _localized_price))
			price_updated.emit(_localized_price)


func _on_android_purchases(purchases: Array) -> void:
	_busy = false
	for p in purchases:
		if str(p.get("sku", "")) == PRODUCT_ID:
			if not bool(p.get("is_acknowledged", false)):
				_android_billing.acknowledgePurchase(str(p.get("purchase_token", "")))
			_grant_pro("Thank you! Sandali Pro unlocked.")


func _on_android_query_response(response: Dictionary) -> void:
	_busy = false
	for p in response.get("purchases", []):
		if str(p.get("sku", "")) == PRODUCT_ID:
			_grant_pro("Sandali Pro restored!")
			return


func _grant_pro(msg: String) -> void:
	_is_pro = true
	_busy = false
	if persistence_enabled:
		StateStore.save_state({"pro_unlocked": true}, state_path)
	entitlement_changed.emit(true)
	purchase_status.emit(msg, false)
