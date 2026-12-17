import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { DevPreviewHarness } from './DevPreviewHarness';

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <DevPreviewHarness />
  </StrictMode>,
);
