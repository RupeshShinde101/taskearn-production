// ========================================
// Razorpay Payment Integration for Workmate4u
// ========================================

// Razorpay Key ID is loaded dynamically from backend (/api/config/public or order response) — never hardcoded.
let RAZORPAY_KEY_ID = '';

// ========================================
// LAZY SDK LOADER
// ========================================
// Razorpay's checkout SDK preloads ~20 JS chunks as soon as it initialises,
// saturating the browser connection pool and causing ERR_INSUFFICIENT_RESOURCES.
// Solution: never load the SDK at page-load time; load it only when the user
// actually triggers a payment action.
let _rzpSDKPromise = null;
function loadRazorpaySDK() {
    if (typeof Razorpay !== 'undefined') return Promise.resolve();
    if (_rzpSDKPromise) return _rzpSDKPromise;
    _rzpSDKPromise = new Promise(function(resolve, reject) {
        var s = document.createElement('script');
        s.src = 'https://checkout.razorpay.com/v1/checkout.js';
        s.async = true;
        s.onload = resolve;
        s.onerror = function() { _rzpSDKPromise = null; reject(new Error('Failed to load Razorpay SDK')); };
        document.head.appendChild(s);
    });
    return _rzpSDKPromise;
}

// ========================================
// PAYMENT FUNCTIONS
// ========================================

/**
 * Initialize Razorpay payment for a task
 * @param {Object} task - Task object
 * @param {Object} user - Current user
 * @param {Function} onSuccess - Callback on successful payment
 * @param {Function} onError - Callback on payment error
 */
async function initiatePayment(task, user, onSuccess, onError) {
    try {
        // Create order on backend
        const orderResponse = await fetch(`${API_BASE_URL}/payments/create-order`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'Authorization': `Bearer ${localStorage.getItem('taskearn_token')}`
            },
            body: JSON.stringify({
                taskId: task.id,
                amount: task.price
            })
        });
        
        const orderData = await orderResponse.json();
        
        if (!orderData.success) {
            throw new Error(orderData.message || 'Failed to create order');
        }

        // Load SDK on demand — never loaded at page-start to avoid ERR_INSUFFICIENT_RESOURCES
        await loadRazorpaySDK();

        // Open Razorpay checkout
        const options = {
            key: orderData.keyId || RAZORPAY_KEY_ID,
            amount: orderData.amount,
            currency: orderData.currency || 'INR',
            name: 'Workmate4u',
            description: `Payment for: ${task.title}`,
            order_id: orderData.orderId,
            handler: async function(response) {
                // Verify payment on backend
                const verifyResponse = await verifyPayment(
                    response,
                    task.id,
                    user.id,
                    task.price
                );
                
                if (verifyResponse.success) {
                    if (onSuccess) onSuccess(verifyResponse);
                    showToast('✅ Payment successful!');
                } else {
                    if (onError) onError(verifyResponse);
                    showToast('❌ Payment verification failed');
                }
            },
            prefill: {
                name: user.name,
                email: user.email,
                contact: user.phone || ''
            },
            notes: {
                task_id: task.id,
                task_title: task.title
            },
            theme: {
                color: '#667eea'
            },
            modal: {
                ondismiss: function() {
                    showToast('Payment cancelled');
                }
            }
        };
        
        const razorpay = new Razorpay(options);
        razorpay.open();
        
    } catch (error) {
        console.error('Payment error:', error);
        if (onError) onError({ message: error.message });
        showToast('❌ ' + error.message);
    }
}


/**
 * Verify payment with backend
 */
async function verifyPayment(razorpayResponse, taskId, userId, amount) {
    try {
        const response = await fetch(`${API_BASE_URL}/payments/verify`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'Authorization': `Bearer ${localStorage.getItem('taskearn_token')}`
            },
            body: JSON.stringify({
                razorpay_order_id: razorpayResponse.razorpay_order_id,
                razorpay_payment_id: razorpayResponse.razorpay_payment_id,
                razorpay_signature: razorpayResponse.razorpay_signature,
                task_id: taskId,
                user_id: userId,
                amount: amount
            })
        });
        
        return await response.json();
    } catch (error) {
        console.error('Verification error:', error);
        return { success: false, message: error.message };
    }
}


/**
 * Get payment history for current user
 */
async function getPaymentHistory(userId) {
    try {
        const response = await fetch(`${API_BASE_URL}/payments/history?user_id=${userId}`, {
            headers: {
                'Authorization': `Bearer ${localStorage.getItem('taskearn_token')}`
            }
        });
        return await response.json();
    } catch (error) {
        console.error('Payment history error:', error);
        return { success: false, payments: [] };
    }
}


/**
 * Create payment button HTML
 */
function createPaymentButton(task, user) {
    return `
        <button class="btn btn-primary" onclick="initiatePayment(
            ${JSON.stringify(task).replace(/"/g, '&quot;')}, 
            ${JSON.stringify(user).replace(/"/g, '&quot;')},
            handlePaymentSuccess,
            handlePaymentError
        )">
            <i class="fas fa-credit-card"></i> Pay ₹${task.price}
        </button>
    `;
}


/**
 * Handle successful payment
 */
function handlePaymentSuccess(response) {
    console.log('Payment successful:', response);
    // Refresh tasks or update UI
    if (typeof renderDashboard === 'function') {
        renderDashboard();
    }
}


/**
 * Handle payment error
 */
function handlePaymentError(error) {
    console.error('Payment failed:', error);
}


/**
 * Add money to wallet using Razorpay
 * @param {number} amount - Amount in INR
 * @param {Function} onSuccess - Callback on successful payment
 * @param {Function} onError - Callback on payment error
 */
async function addMoneyToWallet(amount, onSuccess, onError) {
    // Get user info
    const userStr = localStorage.getItem('taskearn_user') || localStorage.getItem('taskearn_current_user');
    if (!userStr) {
        if (onError) onError({ message: 'Please login first' });
        return;
    }
    
    const user = JSON.parse(userStr);
    
    try {
        // Try to create order on backend first
        let orderId = null;
        let keyId = RAZORPAY_KEY_ID;
        
        try {
            const direct = (window.TASKEARN_API_URL || 'https://taskearn-production-production.up.railway.app/api');
            const proxy = '/.netlify/functions/api-proxy/api';
            const orderOpts = {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'Authorization': `Bearer ${localStorage.getItem('taskearn_token')}`
                },
                body: JSON.stringify({ amount: amount })
            };
            let orderResponse;
            try { orderResponse = await fetch(`${direct}/wallet/create-order`, orderOpts); }
            catch (netErr) {
                console.warn('Direct razorpay create-order failed, using proxy:', netErr && netErr.message);
                orderResponse = await fetch(`${proxy}/wallet/create-order`, orderOpts);
            }
            
            const orderData = await orderResponse.json();
            if (orderData.success) {
                orderId = orderData.orderId;
                keyId = orderData.keyId || orderData.key || orderData.razorpay_key_id || RAZORPAY_KEY_ID;
            }
            if (!keyId) {
                try {
                    let cfgRes;
                    try { cfgRes = await fetch(`${direct}/config/public`); }
                    catch (_) { cfgRes = await fetch(`${proxy}/config/public`); }
                    const cfgData = await cfgRes.json();
                    keyId = cfgData.razorpayKeyId || cfgData.razorpay_key_id || '';
                    if (keyId) RAZORPAY_KEY_ID = keyId;
                } catch (cfgErr) {
                    console.warn('Could not load public Razorpay key:', cfgErr);
                }
            }
        } catch (e) {
            console.log('Backend not available, using client-side Razorpay');
        }
        
        // Check if Razorpay key is configured
        if (!keyId || keyId === 'YOUR_RAZORPAY_KEY_ID') {
            // Demo mode - no real key configured
            if (onError) onError({ 
                message: 'Razorpay not configured. Using demo mode.',
                demo: true 
            });
            return;
        }
        
        // Open Razorpay checkout
        const options = {
            key: keyId,
            amount: amount * 100, // Razorpay expects amount in paise
            currency: 'INR',
            name: 'Workmate4u',
            description: `Add ₹${amount} to Wallet`,
            order_id: orderId, // null for client-side only
            handler: async function(response) {
                // Payment successful
                console.log('Razorpay response:', response);
                
                // Try to verify with backend
                try {
                    const direct2 = (window.TASKEARN_API_URL || 'https://taskearn-production-production.up.railway.app/api');
                    const proxy2 = '/.netlify/functions/api-proxy/api';
                    const verifyOpts = {
                        method: 'POST',
                        headers: {
                            'Content-Type': 'application/json',
                            'Authorization': `Bearer ${localStorage.getItem('taskearn_token')}`
                        },
                        body: JSON.stringify({
                            razorpay_payment_id: response.razorpay_payment_id,
                            razorpay_order_id: response.razorpay_order_id,
                            razorpay_signature: response.razorpay_signature,
                            amount: amount
                        })
                    };
                    let verifyResponse;
                    try { verifyResponse = await fetch(`${direct2}/wallet/verify-payment`, verifyOpts); }
                    catch (netErr) {
                        console.warn('Direct razorpay verify failed, using proxy:', netErr && netErr.message);
                        verifyResponse = await fetch(`${proxy2}/wallet/verify-payment`, verifyOpts);
                    }
                    
                    const result = await verifyResponse.json();
                    if (result.success) {
                        if (onSuccess) onSuccess(result);
                        return;
                    }
                } catch (e) {
                    console.log('Backend verification not available');
                }
                
                // If backend not available, just confirm payment
                if (onSuccess) onSuccess({
                    success: true,
                    paymentId: response.razorpay_payment_id,
                    amount: amount
                });
            },
            prefill: {
                name: user.name || '',
                email: user.email || '',
                contact: user.phone || ''
            },
            notes: {
                type: 'wallet_recharge',
                user_id: user.id
            },
            theme: {
                color: '#4ade80'
            },
            modal: {
                ondismiss: function() {
                    if (onError) onError({ message: 'Payment cancelled', cancelled: true });
                }
            }
        };
        
        // Load SDK on demand — never loaded at page-start to avoid ERR_INSUFFICIENT_RESOURCES
        await loadRazorpaySDK();

        const razorpay = new Razorpay(options);
        razorpay.on('payment.failed', function(response) {
            if (onError) onError({
                message: response.error.description,
                code: response.error.code
            });
        });
        razorpay.open();
        
    } catch (error) {
        console.error('Wallet payment error:', error);
        if (onError) onError({ message: error.message });
    }
}


// Export for use
window.initiatePayment = initiatePayment;
window.verifyPayment = verifyPayment;
window.getPaymentHistory = getPaymentHistory;
window.createPaymentButton = createPaymentButton;
window.addMoneyToWallet = addMoneyToWallet;
