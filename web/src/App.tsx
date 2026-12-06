import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import { CircleView } from './pages/CircleView';

export function App() {
  return (
    <BrowserRouter basename={import.meta.env.BASE_URL.replace(/\/$/, '')}>
      <Routes>
        <Route path="/t/:token" element={<CircleView />} />
        <Route
          path="*"
          element={
            <main className="sc-main">
              <section className="sc-card">
                <h1>SafeCircle</h1>
                <p>Open your personal trip link to follow along.</p>
              </section>
            </main>
          }
        />
      </Routes>
    </BrowserRouter>
  );
}
