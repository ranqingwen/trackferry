import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import './flat';
import './pwa';
import App from './App';
import 'misans/lib/Normal/MiSansVF.min.css';
import './app.css';
createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>);
