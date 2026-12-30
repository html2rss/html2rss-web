import { render } from 'preact';
import { App } from './components/App';
import '@fontsource-variable/manrope';
import '@fontsource/ibm-plex-mono/400.css';
import '@fontsource/ibm-plex-mono/500.css';
import './styles/main.css';

function Root() {
  return <App />;
}

const root = document.querySelector('#app');
if (!root) {
  throw new Error('Missing #app mount node');
}

document.querySelector('.static-shell')?.remove();
render(<Root />, root);
