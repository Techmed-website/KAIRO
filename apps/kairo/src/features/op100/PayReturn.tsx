import { useEffect, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { Spinner } from '../../ui/components';
import { orderStatus, verifyPayment } from './api';
import './op100.css';

/** Paystack sends the student back here. We confirm the payment, then wait for the enrolment to land. */
export default function PayReturn() {
  const [q] = useSearchParams();
  const nav = useNavigate();
  const ref = q.get('reference') || q.get('trxref') || '';
  const [state, setState] = useState<'checking' | 'failed' | 'slow'>('checking');
  const [msg, setMsg] = useState('');

  useEffect(() => {
    if (!ref) { nav('/op100', { replace: true }); return; }
    let stop = false;
    (async () => {
      await verifyPayment(ref);
      for (let i = 0; i < 20 && !stop; i++) {
        try {
          const s = await orderStatus(ref);
          if (s.status === 'enrolled') { nav('/op100', { replace: true }); return; }
          if (s.status === 'failed') { setMsg(s.error ?? ''); setState('failed'); return; }
        } catch { /* order row not visible yet */ }
        if (i === 6) await verifyPayment(ref);
        await new Promise((r) => setTimeout(r, 3000));
      }
      if (!stop) setState('slow');
    })();
    return () => { stop = true; };
  }, [ref, nav]);

  return (
    <div className="page op center">
      {state === 'checking' && <><Spinner label="Confirming your payment" /><p className="muted">Confirming your payment. Please keep this page open.</p></>}
      {state === 'failed' && (
        <div className="card stack-sm">
          <h2>Payment received, enrolment needs a hand</h2>
          <p className="small muted">{msg}</p>
          <p>Send this reference to TECHMED on WhatsApp (07044255045) and we will add you straight away: <b className="num">{ref}</b></p>
          <Link className="btn btn-block" to="/op100">Back to Operation 100</Link>
        </div>
      )}
      {state === 'slow' && (
        <div className="card stack-sm">
          <h2>Still confirming</h2>
          <p>Paystack has not confirmed this payment yet. If you were charged, you will be added automatically within a few minutes.</p>
          <p className="small">Reference: <b className="num">{ref}</b></p>
          <Link className="btn btn-block" to="/op100">Check again</Link>
        </div>
      )}
    </div>
  );
}
