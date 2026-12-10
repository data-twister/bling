import '../css/app.css';
import Finalize from './Finalize.svelte';
import { initStripe } from './stripe';

const el = document.getElementById('__bling-app')!;
const props = JSON.parse(el.dataset.props);

if (!props.provider || props.provider === 'stripe') {
  const pk = document.querySelector('meta[name="stripe-pk"]')?.getAttribute('content');
  if (pk) {
    initStripe(pk);
  }
}

new Finalize({
  target: el,
  props: { _props: props },
});
