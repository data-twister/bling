import type { BillingProvider } from './types';

let stripe: any = null;

export function initStripe(pk: string) {
  if ((window as any).Stripe && pk) {
    stripe = (window as any).Stripe(pk);
  }
}

export function getStripe() {
  return stripe;
}

export function getProvider(): BillingProvider {
  const attr = document
    .querySelector('meta[name="billing-provider"]')
    ?.getAttribute('content');

  if (attr === 'braintree' || attr === 'square' || attr === 'stripe' || attr === 'adyen') {
    return attr;
  }

  return 'stripe';
}

export function getPublicKey(): string {
  return (
    document.querySelector('meta[name="billing-pk"]')?.getAttribute('content') ||
    document.querySelector('meta[name="stripe-pk"]')?.getAttribute('content') ||
    ''
  );
}
