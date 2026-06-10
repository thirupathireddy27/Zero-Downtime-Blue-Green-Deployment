const express = require('express');
const { Pool } = require('pg');

const app = express();
app.use(express.json());

const PORT = process.env.PORT || 8080;
const DATABASE_URL = process.env.DATABASE_URL;

const pool = new Pool({
  connectionString: DATABASE_URL,
});

let isShuttingDown = false;
let activeRequests = 0;

// Dynamic Feature Flags (In-memory, initialized from env vars)
const features = {
  phoneNumber: process.env.FEATURE_PHONE_NUMBER === 'true',
  profilePicture: process.env.FEATURE_PROFILE_PICTURE === 'true'
};

// Track active requests to assist in graceful shutdown
app.use((req, res, next) => {
  activeRequests++;
  res.on('finish', () => {
    activeRequests--;
  });
  next();
});

// Helper to ensure database table exists on startup
async function initDb() {
  const query = `
    CREATE TABLE IF NOT EXISTS users (
      id SERIAL PRIMARY KEY,
      username VARCHAR(255) NOT NULL,
      email VARCHAR(255) NOT NULL
    );
  `;
  try {
    await pool.query(query);
    console.log("Database connection established");
  } catch (err) {
    console.error("Database connection failed:", err);
  }
}

// Version and Features Endpoint
app.get('/api/version', (req, res) => {
  res.json({
    version: "2.0.0",
    environment: "green",
    features: {
      phoneNumber: features.phoneNumber,
      profilePicture: features.profilePicture
    }
  });
});

// Feature Flags APIs
app.get('/api/features', (req, res) => {
  res.json({
    phoneNumber: features.phoneNumber,
    profilePicture: features.profilePicture
  });
});

app.put('/api/features/:name', (req, res) => {
  const name = req.params.name;
  const { enabled } = req.body;

  if (enabled === undefined || typeof enabled !== 'boolean') {
    return res.status(400).json({ error: 'enabled boolean is required' });
  }

  if (name === 'phoneNumber' || name === 'profilePicture') {
    features[name] = enabled;
    res.json({ message: `Feature ${name} updated.` });
  } else {
    res.status(404).json({ error: `Feature ${name} not found` });
  }
});

// Health Checks
app.get('/health', (req, res) => {
  res.json({ status: 'healthy' });
});

app.get('/health/live', (req, res) => {
  res.json({ status: 'live' });
});

app.get('/health/ready', async (req, res) => {
  if (isShuttingDown) {
    return res.status(503).json({ status: 'unhealthy', reason: 'shutting down' });
  }
  try {
    await pool.query('SELECT 1');
    res.json({ status: 'ready' });
  } catch (err) {
    res.status(503).json({ status: 'unhealthy', reason: 'database connection failed' });
  }
});

// CRUD Endpoints for Users
app.post('/api/users', async (req, res) => {
  if (isShuttingDown) {
    return res.status(503).json({ error: 'Server is shutting down' });
  }
  const { username, email, phone_number, profile_picture_url } = req.body;
  if (!username || !email) {
    return res.status(400).json({ error: 'Username and email are required' });
  }

  try {
    const columns = ['username', 'email'];
    const values = [username, email];

    if (features.phoneNumber && phone_number !== undefined) {
      columns.push('phone_number');
      values.push(phone_number);
    }
    if (features.profilePicture && profile_picture_url !== undefined) {
      columns.push('profile_picture_url');
      values.push(profile_picture_url);
    }

    const placeholders = columns.map((_, i) => `$${i + 1}`).join(', ');
    const query = `INSERT INTO users (${columns.join(', ')}) VALUES (${placeholders}) RETURNING *`;

    const result = await pool.query(query, values);
    const user = result.rows[0];

    // Return fields conditionally based on feature flags
    const responseUser = {
      id: user.id,
      username: user.username,
      email: user.email
    };
    if (features.phoneNumber) {
      responseUser.phone_number = user.phone_number;
    }
    if (features.profilePicture) {
      responseUser.profile_picture_url = user.profile_picture_url;
    }

    res.status(201).json(responseUser);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Internal Server Error' });
  }
});

app.get('/api/users/:id', async (req, res) => {
  const id = parseInt(req.params.id, 10);
  if (isNaN(id)) {
    return res.status(400).json({ error: 'Invalid user ID' });
  }

  try {
    const result = await pool.query('SELECT * FROM users WHERE id = $1', [id]);
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }
    const user = result.rows[0];

    const responseUser = {
      id: user.id,
      username: user.username,
      email: user.email
    };
    if (features.phoneNumber) {
      responseUser.phone_number = user.phone_number;
    }
    if (features.profilePicture) {
      responseUser.profile_picture_url = user.profile_picture_url;
    }

    res.json(responseUser);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Internal Server Error' });
  }
});

app.put('/api/users/:id', async (req, res) => {
  if (isShuttingDown) {
    return res.status(503).json({ error: 'Server is shutting down' });
  }
  const id = parseInt(req.params.id, 10);
  if (isNaN(id)) {
    return res.status(400).json({ error: 'Invalid user ID' });
  }
  const { username, email, phone_number, profile_picture_url } = req.body;
  if (!username || !email) {
    return res.status(400).json({ error: 'Username and email are required' });
  }

  try {
    let query = 'UPDATE users SET username = $1, email = $2';
    const values = [username, email];
    let paramIndex = 3;

    if (features.phoneNumber && phone_number !== undefined) {
      query += `, phone_number = $${paramIndex}`;
      values.push(phone_number);
      paramIndex++;
    }
    if (features.profilePicture && profile_picture_url !== undefined) {
      query += `, profile_picture_url = $${paramIndex}`;
      values.push(profile_picture_url);
      paramIndex++;
    }

    query += ` WHERE id = $${paramIndex} RETURNING *`;
    values.push(id);

    const result = await pool.query(query, values);
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }
    const user = result.rows[0];

    const responseUser = {
      id: user.id,
      username: user.username,
      email: user.email
    };
    if (features.phoneNumber) {
      responseUser.phone_number = user.phone_number;
    }
    if (features.profilePicture) {
      responseUser.profile_picture_url = user.profile_picture_url;
    }

    res.json(responseUser);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Internal Server Error' });
  }
});

app.delete('/api/users/:id', async (req, res) => {
  if (isShuttingDown) {
    return res.status(503).json({ error: 'Server is shutting down' });
  }
  const id = parseInt(req.params.id, 10);
  if (isNaN(id)) {
    return res.status(400).json({ error: 'Invalid user ID' });
  }

  try {
    const result = await pool.query('DELETE FROM users WHERE id = $1 RETURNING id', [id]);
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }
    res.status(204).end();
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Internal Server Error' });
  }
});

const server = app.listen(PORT, async () => {
  await initDb();
  console.log(`Green v2.0.0 app listening on port ${PORT}`);
});

// Graceful Shutdown Logic
process.on('SIGTERM', () => {
  console.log('Received SIGTERM. Initiating graceful shutdown...');
  isShuttingDown = true;

  const gracePeriodMs = 15000;
  
  const checkShutdown = setInterval(() => {
    if (activeRequests === 0) {
      console.log('No active requests. Closing server...');
      clearInterval(checkShutdown);
      server.close(() => {
        pool.end(() => {
          console.log('Database pool and server closed. Exiting.');
          process.exit(0);
        });
      });
    } else {
      console.log(`Waiting for ${activeRequests} active request(s) to complete...`);
    }
  }, 1000);

  // Hard timeout to force close
  setTimeout(() => {
    console.log('Grace period expired. Forcing shutdown.');
    clearInterval(checkShutdown);
    server.close(() => {
      pool.end(() => {
        process.exit(0);
      });
    });
  }, gracePeriodMs);
});
