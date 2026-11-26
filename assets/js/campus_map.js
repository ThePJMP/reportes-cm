import L from "./leaflet_global"

// Bubble map. A marker: {name, lat, lng, detail, value, color, state, radius}.
// Initial data comes in data-markers and changes (week, metric) via the
// "markers" event. No marker images: they are circles, so no Leaflet asset files.
export const CampusMap = {
  mounted() {
    this.map = L.map(this.el, {scrollWheelZoom: false})
    this.layer = L.layerGroup().addTo(this.map)

    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: "&copy; OpenStreetMap"
    }).addTo(this.map)

    this.draw(JSON.parse(this.el.dataset.markers || "[]"), true)
    this.handleEvent("markers", ({markers}) => this.draw(markers, false))
  },

  draw(markers, fit) {
    this.layer.clearLayers()

    const points = markers.map(m => {
      const point = [m.lat, m.lng]
      const value = m.value === null || m.value === undefined ? "Sin registro de asistencia" : `${Math.round(m.value)}`

      L.circleMarker(point, {
        radius: m.radius, weight: 2, color: "#fff", fillColor: m.color, fillOpacity: 0.8
      })
        .bindPopup(
          `<strong>${escapeHtml(m.name)}</strong><br>${escapeHtml(value)} · ${escapeHtml(m.state)}` +
            (m.detail ? `<br>${escapeHtml(m.detail)}` : "")
        )
        .addTo(this.layer)

      return point
    })

    if (!fit || points.length === 0) return
    if (points.length === 1) this.map.setView(points[0], 15)
    else this.map.fitBounds(points, {padding: [30, 30]})
  }
}

const escapeHtml = s => String(s).replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]))
