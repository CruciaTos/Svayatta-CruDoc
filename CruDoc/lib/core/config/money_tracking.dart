/// Whether CruDoc records money by itself. Off at launch: nothing about money
/// is added unless the clinic enters it, and patients pay the clinic's own UPI
/// ID or bank account. A setting will turn it on later.
///
/// On, completing a visit books its fee (or a pending due), and clinics can
/// connect Razorpay so bills turn Paid on their own.
///
/// Paying CruDoc for a plan or page credits does not depend on this.
bool autoMoneyTracking = false;
