lines = open(r'C:\Users\therh\Desktop\ToDo\backend\server.py', encoding='utf-8').readlines()

# === Fix 1: create_wallet_topup_order ===
# Replace lines 6620-6635 (0-indexed 6619-6634, exclusive end 6635)
new_topup = [
    "        data = request.get_json()\n",
    "        # Frontend sends amount in RUPEES. Convert to paise for Razorpay.\n",
    "        amount_rupees = int(data.get('amount', 0))\n",
    "        \n",
    "        print(f'  Amount (raw rupees from frontend): {amount_rupees}')\n",
    "        \n",
    "        if amount_rupees < 10:  # Minimum Rs.10\n",
    "            return jsonify({'success': False, 'message': 'Minimum top-up is Rs.10'}), 400\n",
    "        if amount_rupees > 100000:  # Maximum Rs.1,00,000 per transaction\n",
    "            return jsonify({'success': False, 'message': 'Maximum top-up is Rs.1,00,000'}), 400\n",
    "        \n",
    "        amount = amount_rupees * 100  # Convert to paise for Razorpay\n",
    "        \n",
    "        print(f'  Amount (converted): {amount} paise (Rs.{amount_rupees})')\n",
    "        \n",
]

# lines 6619 to 6635 (0-indexed), replace 6620-6635 block (indices 6619..6634)
start1 = 6619  # 0-indexed = line 6620
end1   = 6635  # 0-indexed exclusive = up to but not including line 6636
lines[start1:end1] = new_topup
print(f"Fix 1: replaced lines {start1+1}-{end1} with {len(new_topup)} lines")

# === Fix 2: verify_wallet_topup ===
# Find function
verify_fn = None
for i, l in enumerate(lines):
    if 'def verify_wallet_topup' in l:
        verify_fn = i
        break

# Find DEFENSIVE comment inside verify function
defensive_i = None
for i in range(verify_fn, verify_fn + 30):
    if 'DEFENSIVE' in lines[i]:
        defensive_i = i
        break

# Block start: data = request.get_json() inside verify
block_start = None
for i in range(verify_fn, verify_fn + 10):
    if "data = request.get_json()" in lines[i]:
        block_start = i
        break

# Block end: first line with 'if not all' or 'CRITICAL'
block_end = None
for i in range(block_start, block_start + 25):
    if 'if not all' in lines[i] or 'CRITICAL' in lines[i]:
        block_end = i
        break

print(f"Fix 2: verify block at lines {block_start+1}-{block_end} (0-indexed {block_start}-{block_end})")

new_verify = [
    "        data = request.get_json()\n",
    "        payment_id = data.get('paymentId')\n",
    "        order_id = data.get('orderId')\n",
    "        signature = data.get('signature')\n",
    "        # Amount is in PAISE (sent from Flutter's _pendingTopUpAmountPaise)\n",
    "        amount = float(data.get('amount', 0))\n",
    "        \n",
    "        print('[WALLET] ===== WALLET TOP-UP VERIFICATION =====')\n",
    "        print(f'[WALLET] Order ID: {order_id}')\n",
    "        print(f'[WALLET] Payment ID: {payment_id}')\n",
    "        print(f'[WALLET] Amount: {amount} paise = Rs.{amount/100}')\n",
    "        print(f'[WALLET] User: {request.user_id}')\n",
    "        \n",
]

lines[block_start:block_end] = new_verify

open(r'C:\Users\therh\Desktop\ToDo\backend\server.py', 'w', encoding='utf-8').writelines(lines)
print("Done - wallet fixes applied successfully.")
