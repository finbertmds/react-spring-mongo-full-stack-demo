import axios from "axios";

const instance = axios.create({
  baseURL: window.__STUDENT_APP_CONFIG__?.apiUrl ?? process.env.REACT_APP_API_URL,
  headers: {
    "Content-type": "application/json"
  }
});

export default instance;
