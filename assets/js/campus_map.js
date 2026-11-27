import L from "./leaflet_global"
import "../vendor/leaflet-heat"

// Campus map. A marker: {name, lat, lng, detail, value, weight, color, state, radius}.
// Initial data comes in data-markers/data-mode; filter, week, metric and mode changes
// arrive via the "markers" event. Markers are circles (no Leaflet image assets).
export const CampusMap = {
  mounted() {
    this.map = L.map(this.el, {scrollWheelZoom: false})
    this.layer = L.layerGroup().addTo(this.map)

    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: "&copy; OpenStreetMap"
    }).addTo(this.map)

    // Legend is server-rendered outside this element; start collapsed on small screens.
    if (window.matchMedia("(max-width: 639px)").matches)
      document.getElementById("map-legend")?.removeAttribute("open")

    this.draw(JSON.parse(this.el.dataset.markers || "[]"), this.el.dataset.mode, true)
    this.handleEvent("markers", ({markers, mode}) => this.draw(markers, mode, false))
  },

  draw(markers, mode, fit) {
    this.layer.clearLayers()
    const heat = mode === "heatmap"

    if (heat) {
      // Only recorded values (including explicit 0): campuses without a record are left out.
      // shortcut: weight is relative to the largest value shown; a 0 adds no heat.
      const pts = markers.filter(m => typeof m.weight === "number").map(m => [m.lat, m.lng, m.weight])
      L.heatLayer(pts, {radius: 32, blur: 24, max: 1, minOpacity: 0.25}).addTo(this.layer)
    }

    // Largest first, so small markers stay on top of overlapping big ones.
    const sorted = [...markers].sort((a, b) => b.radius - a.radius)

    sorted.forEach(m => {
      const value = m.value === null || m.value === undefined ? "Sin registro de asistencia" : `${Math.round(m.value)}`
      const marker = heat
        // Near-invisible hit target so campus details stay reachable in heatmap mode.
        ? L.circleMarker([m.lat, m.lng], {radius: 9, weight: 1.5, color: "#fff", fillColor: "#1f2937", fillOpacity: 0.55})
        : L.circleMarker([m.lat, m.lng], {radius: m.radius, weight: 2, color: "#fff", fillColor: m.color, fillOpacity: 0.75})

      marker
        .bindPopup(
          `<strong>${escapeHtml(m.name)}</strong><br>${escapeHtml(value)} · ${escapeHtml(m.state)}` +
            (m.detail ? `<br>${escapeHtml(m.detail)}` : "")
        )
        .addTo(this.layer)
    })

    const points = markers.map(m => [m.lat, m.lng])
    if (!fit || points.length === 0) return
    if (points.length === 1) this.map.setView(points[0], 15)
    else this.map.fitBounds(points, {padding: [30, 30]})
  }
}

const escapeHtml = s => String(s).replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]))
