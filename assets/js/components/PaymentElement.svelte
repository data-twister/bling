<script lang="ts">
import { setupPayment, storePaymentMethod } from '../api';
import { props } from '../store';
import { getProvider, getPublicKey, getStripe } from '../stripe';
import type { Props } from '../types';
import Button from './Button.svelte';
import { onMount } from 'svelte';

export let onSuccess: (response: { props: Props }) => void;

export let returnUrl = $props.finalize_url;

enum PaymentStatus {
  GettingClientSecret,
  EnteringCardInfo,
  Submitting,
  Success,
  Error,
}

const provider = $props.provider || getProvider();
const stripe = getStripe();

let clientSecret: string | null = null;
let elements: any;
let braintreeInstance: any;
let squareCard: any;
let setupError = '';
let paymentStatus = PaymentStatus.GettingClientSecret;

onMount(async () => {
  paymentStatus = PaymentStatus.GettingClientSecret;
  try {
    const response = await setupPayment();
    clientSecret = response.client_secret;
    paymentStatus = PaymentStatus.EnteringCardInfo;
  } catch (err: any) {
    paymentStatus = PaymentStatus.Error;
    setupError = err?.message || 'Unable to initialize payment form.';
  }
});

function setupPaymentElement(el: HTMLDivElement) {
  if (provider === 'stripe') {
    elements = stripe.elements({ clientSecret });
    const paymentElement = elements.create('payment');
    paymentElement.mount(`#${el.id}`);
  } else if (provider === 'braintree') {
    const braintree = (window as any).braintree;
    if (!braintree) {
      setupError = 'Braintree SDK failed to load.';
      return;
    }

    braintree.dropin.create(
      {
        authorization: clientSecret,
        container: `#${el.id}`,
      },
      (createErr: any, instance: any) => {
        if (createErr) {
          setupError = createErr.message;
          return;
        }
        braintreeInstance = instance;
      }
    );
  } else if (provider === 'square') {
    const Square = (window as any).Square;
    if (!Square) {
      setupError = 'Square SDK failed to load.';
      return;
    }

    (async () => {
      try {
        const rawKey = clientSecret || getPublicKey();
        const [appId, locationId] = rawKey.split(':');
        const payments = Square.payments(appId, locationId);
        squareCard = await payments.card();
        await squareCard.attach(`#${el.id}`);
      } catch (err: any) {
        setupError = err?.message || 'Square card form failed to initialize.';
      }
    })();
  }
}

async function submitPaymentMethod() {
  paymentStatus = PaymentStatus.Submitting;
  setupError = '';

  try {
    let paymentToken: string | null = null;

    if (provider === 'stripe') {
      const { error, setupIntent } = await stripe.confirmSetup({
        elements,
        redirect: 'if_required',
        confirmParams: { return_url: returnUrl },
      });

      if (error) {
        throw new Error(error.message);
      }
      if (!setupIntent?.payment_method) {
        throw new Error('Something went wrong. Please try again.');
      }

      paymentToken = setupIntent.payment_method;
    } else if (provider === 'braintree') {
      if (!braintreeInstance) {
        throw new Error('Payment form is still loading.');
      }

      const payload: any = await new Promise((resolve, reject) => {
        braintreeInstance.requestPaymentMethod((err: any, res: any) => {
          if (err) reject(err);
          else resolve(res);
        });
      });

      paymentToken = payload.nonce;
    } else if (provider === 'square') {
      if (!squareCard) {
        throw new Error('Card input is still loading.');
      }

      const result = await squareCard.tokenize();
      if (result.status !== 'OK') {
        const msg = result.errors?.[0]?.message || 'Card verification failed.';
        throw new Error(msg);
      }

      paymentToken = result.token;
    }

    if (!paymentToken) {
      throw new Error('Could not obtain a payment token.');
    }

    const response = await storePaymentMethod(paymentToken, $props.plan_id);
    onSuccess(response);
    paymentStatus = PaymentStatus.Success;
  } catch (err: any) {
    paymentStatus = PaymentStatus.Error;
    setupError = err?.message || 'Payment method setup failed.';
  }
}
</script>

{#if paymentStatus === PaymentStatus.GettingClientSecret}
  <p>Loading...</p>
{:else if paymentStatus === PaymentStatus.Success}
  <p>Success!</p>
{:else if clientSecret}
  <form on:submit|preventDefault={submitPaymentMethod}>
    <div id="bling-payment-form" use:setupPaymentElement />

    {#if setupError}
      <p class="text-red-600 mt-2">{setupError}</p>
    {/if}

    <div class="mt-4">
      <Button
        type="submit"
        disabled={paymentStatus === PaymentStatus.Submitting}
        class="w-full justify-center"
      >
        Save
      </Button>
    </div>
  </form>
{/if}
