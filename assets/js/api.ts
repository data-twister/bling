import wretch from 'wretch';
import type { Props } from './types';

const el = document.getElementById('__bling-app')!;
const props = JSON.parse(el.dataset.props);

const url = new URL(props.base_url);
url.search = '';

export const api = wretch(url.toString(), { mode: 'cors' }).headers({
  'x-csrf-token': document
    .querySelector('meta[name="csrf-token"]')!
    .getAttribute('content')!,
});

export function setupPayment() {
  return api
    .url('/setup-payment')
    .post()
    .json<{ client_secret: string }>();
}

export function storePaymentMethod(paymentMethodId: string, planId?: string | null) {
  const endpoint = props.provider === 'stripe' ? '/store-payment' : '/payment-method';

  return api
    .url(endpoint)
    .post({
      payment_method_id: paymentMethodId,
      ...(planId ? { plan: planId } : {}),
    })
    .json<{ props: Props }>();
}
